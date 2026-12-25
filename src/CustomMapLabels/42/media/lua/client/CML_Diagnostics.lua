local uiText=require("CML_GlyphFallback").translate
-- On-demand inventory of managed label sources. No live symbol enumeration,
-- state changes, file reloads or per-frame work. Keep rows free of Java refs.
local Map=require("CML_MapIndex")
local Registry=require("CML_Registry")
local Engine=require("CML_Engine")
local Tracker=require("CML_SymbolTracker")
local Names=require("CML_MapNames")
local Diagnostics={}
local order={"Maps","UnknownMaps","Stacks","Scopes","Icons","Duplicates","Bounds"}
local PAGE=40
-- The home view uses plain-language groups while retaining category pages for
-- exact rows and stable callers.
local GROUPS={
    {key="NeedsAction",categories={"Icons","Bounds"},style="warn"},
    {key="Review",categories={"Scopes","Duplicates","UnknownMaps"},style="review"},
    {key="MapData",categories={"Maps","Stacks"},style="info"},
}

local function tr(key)
    return uiText("UI_CML_Coverage_"..key)
end

local function row(list,title,detail,anchor,style)
    local item={title=Registry.singleLine(title),detail=Registry.singleLine(detail),
        anchor=anchor,style=style}
    list[#list+1]=item
    return item
end

local function warn(report,key)
    if report.warnings[key] then return end
    report.warnings[key]=true
    report.alerts=report.alerts or {}
    row(report.alerts,tr(key),"",nil,"warn")
end

local function point(x,y)
    return "("..tostring(x)..", "..tostring(y)..")"
end

local function finite(n)
    return type(n)=="number" and n==n and math.abs(n)<1e30
end

local function readBounds(api)
    local x,y=api:getMinXInSquares(),api:getMinYInSquares()
    local right,bottom=api:getMaxXInSquares(),api:getMaxYInSquares()
    if finite(x) and finite(y) and finite(right) and finite(bottom) and right>x and bottom>y then
        -- The B42 map API returns inclusive squares. Anchors may be fractional.
        return {x=x,y=y,right=right+1,bottom=bottom+1}
    end
end

-- indexDirectory verifies the lot touching the grid's northwest corner.
-- Its intersection with the 300-square cell may be much smaller than half.
local function insideFirstLot(cell)
    local start=cell*300
    local edge=(math.floor(start/256)+1)*256
    return start+math.floor((edge-start)/2)
end

local function inventory(r,j)
    local anchors,names={},{}
    for _,entry in ipairs(j.maps) do
        names[entry]=Names.directory(entry.dir,entry.modId,entry.ambiguous)
    end
    if j.unresolved or #j.maps==0 then warn(r,"IndexIncomplete") end
    if not j.unresolved then
        Map.visitStacks(function(part)
            local dirs,titles={},{}
            local function push(entry)
                dirs[#dirs+1]=entry.dir
                titles[#titles+1]=names[entry]
            end
            local cell=part.first
            local a={x=insideFirstLot(cell.x),y=insideFirstLot(cell.y)}
            for _,entry in ipairs(cell.maps) do
                anchors[entry]=anchors[entry] or a
                if not j.vanilla or entry.rank<j.vanilla.rank then push(entry) end
            end
            if #dirs>0 and j.vanilla then push(j.vanilla) end
            if #dirs>=2 then
                local raw,title=table.concat(dirs," > "),table.concat(titles," > ")
                local detail=part.count.." "..tr("GridCount").."  /  "..tr("GridBox").." "..
                    point(part.x1,part.y1).." - "..point(part.x2,part.y2)
                if raw~=title then detail=detail.."  /  "..raw end
                row(r.Stacks,title,detail,a)
            end
        end)
    end
    local byId={}
    for _,entry in ipairs(j.maps) do
        if entry.lots or entry.issue or entry==j.vanilla then
            local title="#"..entry.rank.."  "..Names.caption(names[entry],entry.dir)
            local a=anchors[entry] or entry.lotAnchor
            local detail=entry.modId or ""
            if entry.workshopId then detail=detail.." / "..entry.workshopId end
            if entry.issue then
                detail=tr(entry.issue).."  "..detail
            elseif entry==j.vanilla then
                detail=tr("Base")
            else
                local id=entry.modId
                byId[id]=byId[id] or {}
                table.insert(byId[id],entry)
                if not Map.catalog(entry) then row(r.UnknownMaps,title,detail,a) end
                if j.vanilla and entry.rank>j.vanilla.rank then detail=tr("AfterBase").."  "..detail end
                detail=detail.."  /  "..entry.lotCount.." "..tr("Lot")
            end
            row(r.Maps,title,detail,a,entry.issue and "warn" or nil)
        end
    end
    return byId
end

-- Group by pack and ID. Only the pack's own declared dependencies may
-- attribute an icon. A failed definition lookup is not evidence of absence.
local function missingIcons(r,missing)
    local packs={}
    for pid in pairs(missing) do packs[#packs+1]=pid end
    table.sort(packs)
    for _,pid in ipairs(packs) do
        local hits,ids,refs=missing[pid],{},{}
        for id in pairs(hits) do ids[#ids+1]=id end
        table.sort(ids)
        if CustomMapLabels.coverageIconSources then
            local ok,mods=pcall(CustomMapLabels.coverageIconSources,pid,ids)
            if not ok then
                warn(r,"Partial")
            else
                for _,mod in ipairs(mods) do
                    local name=mod.name~="" and mod.name or mod.modId
                    if mod.workshopId~="" then name=name.." ["..mod.workshopId.."]" end
                    if name~="" then
                        for _,id in ipairs(mod.symbolIds) do
                            refs[id]=(refs[id] and refs[id].." / " or "")..name
                        end
                    end
                end
            end
        end
        for _,id in ipairs(ids) do
            local hit=hits[id]
            row(r.Icons,pid.."  /  "..id.."  x"..hit.n.."  /  "..(refs[id] or tr("NoAttribution")),
                hit.source.."  "..point(hit.x,hit.y),hit,"warn")
        end
    end
end

-- Exact coordinates, same content and kind, intersecting zoom intervals.
-- Sort each collision group once and retain a real overlapping partner.
local function duplicates(r,groups)
    for _,items in ipairs(groups) do
        table.sort(items,function(a,b)
            if a.lo~=b.lo then return a.lo<b.lo end
            return a.source<b.source
        end)
        local last=items[1]
        for i=2,#items do
            local a=items[i]
            if last.hi>=a.lo then
                row(r.Duplicates,point(a.x,a.y).."  "..a.name,last.source.."  /  "..a.source,a,"warn")
            end
            if a.hi>last.hi then last=a end
        end
    end
end

local function scan(r,j,api,byId)
    local boundsOK,b=pcall(readBounds,api)
    if not boundsOK or not b then b=nil; warn(r,"NoBounds") end
    local scopes,defined,missing,at,groups={},{},{},{},{}
    local function checkScope(ids,pid,rid,a)
        local key=pid.."/"..rid
        local scope=scopes[key]
        if not scope then
            scope={entries={},n=0,ids=table.concat(ids,", ")}
            scopes[key]=scope
            for _,id in ipairs(ids) do
                for _,entry in ipairs(byId[Registry.trimLeadingSlash(id)] or {}) do
                    table.insert(scope.entries,entry)
                end
            end
        end
        if not Map.scopeContains(scope.entries,a.x,a.y) then
            scope.n=scope.n+1
            if not scope.first then scope.first=a end
        end
    end
    local function visit(x,y,ids,name,source,native,owner,kind,pid,rid,lo,hi)
        if native then return end
        r.checked=r.checked+1
        if not finite(x) or not finite(y) or (b and (x<b.x or y<b.y or x>=b.right or y>=b.bottom)) then
            row(r.Bounds,point(x,y).."  "..name,source,nil,"warn")
            return
        end
        local a={x=x,y=y,source=source or "",name=name}
        if pid and ids and ids~=Map.GLOBAL_SCOPE and not j.unresolved and #j.maps>0 then checkScope(ids,pid,rid,a) end
        if Map.hidden(x,y,ids) then return end
        if pid and kind=="text" and not Tracker.isTrackableText(name) then return end
        if kind=="texture" then
            if defined[name]==nil then
                local ok,def=pcall(function()
                    return MapSymbolDefinitions.getInstance():getSymbolById(name)
                end)
                if not ok then warn(r,"NoDefinitions"); defined[name]="unknown"
                else defined[name]=def~=nil end
            end
            if defined[name]~=true then
                if defined[name]==false and pid then
                    missing[pid]=missing[pid] or {}
                    local hit=missing[pid][name] or a
                    hit.n=(hit.n or 0)+1
                    missing[pid][name]=hit
                end
                return
            end
        end
        a.lo,a.hi=lo or 0,hi or 24
        local key=(kind or "text").."/"..name
        at[x]=at[x] or {}
        at[x][y]=at[x][y] or {}
        local items=at[x][y][key]
        if not items then
            at[x][y][key]={a}
        else
            if #items==1 then groups[#groups+1]=items end
            items[#items+1]=a
        end
    end
    local ok,warning=pcall(Engine.visitCoverageLabels,visit)
    if not ok then warn(r,"Partial") elseif warning then warn(r,warning) end
    local keys={}
    for key,s in pairs(scopes) do if s.first then keys[#keys+1]=key end end
    table.sort(keys)
    for _,key in ipairs(keys) do
        local s=scopes[key]
        local a=s.first
        local detail=#s.entries==0 and tr("NoTerrain") or tr("OffTerrain")
        row(r.Scopes,key.."  x"..s.n.."  "..point(a.x,a.y),
            detail.."  "..s.ids.."  /  "..a.source,a,"warn")
    end
    missingIcons(r,missing)
    duplicates(r,groups)
end

function Diagnostics.inspect(api,ui)
    local r={summary={},alerts={},warnings={},checked=0}
    for _,key in ipairs(order) do r[key]={} end
    local j=Map.ensure()
    if not j then warn(r,"Pending") end
    if j then
        if Engine.isDirty() then warn(r,"NotReady") end
        local byId=inventory(r,j)
        scan(r,j,api,byId)
    end
    -- The optional board provider is deliberately kept outside the label scan.
    -- A missing provider simply omits this read-only section.
    local provider=CustomMapLabels and CustomMapLabels.canvasDiagnostics
    if ui and provider then
        local ok,extra=pcall(provider,ui)
        if ok and type(extra)=="table" and type(extra.rows)=="table" then
            r.canvasCount=extra.count
            if #extra.rows>0 then
                r.Canvas,r.canvasTitle,r.canvasHint={},extra.title,extra.hint
                for _,v in ipairs(extra.rows) do row(r.Canvas,v.title,v.detail) end
            end
        elseif not ok then
            warn(r,"Partial")
        end
    end
    r.incomplete=#r.alerts>0
    if r.incomplete then
        row(r.summary,tr("DataIncomplete"),tr("DataIncompleteHint"),nil,"warn")
    else
        row(r.summary,tr("Checked").."  "..r.checked,tr("OpenGroup"),nil,"header")
    end
    for _,def in ipairs(GROUPS) do
        local showAlerts=def.key=="NeedsAction" and #r.alerts>0
        local showCanvas=def.key=="MapData" and r.Canvas
        local show=showAlerts
        for _,key in ipairs(def.categories) do if #r[key]>0 then show=true end end
        if show then
            row(r.summary,tr(def.key),tr(def.key.."Hint"),nil,def.style)
            if showAlerts then
                for _,item in ipairs(r.alerts) do r.summary[#r.summary+1]=item end
            end
            for _,key in ipairs(def.categories) do
                local n=#r[key]
                if n>0 then
                    row(r.summary,"> "..tr("Diag"..key).."  "..n,tr("Hint"..key),nil,"winner").group=key
                end
            end
        end
        if showCanvas then
            local prefix=show and "" or tr("MapData").." / "
            row(r.summary,"> "..prefix..r.canvasTitle,r.canvasHint,nil,"winner").group="Canvas"
        end
    end
    return r
end

function Diagnostics.page(r,group,page)
    if not group or not r[group] or #r[group]==0 then return r.summary end
    local items=r[group]
    local pages=math.ceil(#items/PAGE)
    page=math.min(page or 1,pages)
    local rows={}
    row(rows,"< "..tr("Overview"),(group=="Canvas" and r.canvasTitle or tr("Diag"..group)).."  "..page.."/"..pages,nil,"header").home=true
    if page>1 then row(rows,"< "..tr("Previous"),"",nil,"winner").page=page-1 end
    for i=(page-1)*PAGE+1,math.min(page*PAGE,#items) do rows[#rows+1]=items[i] end
    if page<pages then row(rows,"> "..tr("Next"),"",nil,"winner").page=page+1 end
    return rows
end

-- Copy the entire selected category, including rows outside the visible page.
function Diagnostics.report(r,group)
    local rows={}
    for _,item in ipairs(r.summary) do rows[#rows+1]=item end
    for _,key in ipairs(order) do
        if (not group or group==key) and #r[key]>0 then
            row(rows,"--- "..tr("Diag"..key).." ---","")
            for _,item in ipairs(r[key]) do rows[#rows+1]=item end
        end
    end
    if r.Canvas and (not group or group=="Canvas") then
        row(rows,"--- "..r.canvasTitle.." ---","")
        for _,item in ipairs(r.Canvas) do rows[#rows+1]=item end
    end
    return rows
end

return Diagnostics
