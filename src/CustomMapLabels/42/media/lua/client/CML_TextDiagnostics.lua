-- Manual, map-local B42 text scan. Only an explicit, verified hide can sync.
-- start(map,Engine,options) -> job or nil,reason. Call job:step() once per
-- frame and job:cancel() when closing. Only job:page() returns public text.
local MapText=require("CML_MapText")
local Ignore=require("CML_DiagnosticIgnores")
local PersonalEditor=require("CML_PersonalEditor")
local Engine=require("CML_Engine")
local D={}
local CELL=128
local function finite(n)
    return type(n)=="number" and n==n and math.abs(n)<1e12
end
local function limit(v,default,maximum)
    if v==nil then return default end
    assert(finite(v) and v>=1 and v==math.floor(v))
    return math.min(v,maximum)
end
local function copy(t)
    local dst={}
    for k,v in pairs(t) do dst[k]=v end
    return dst
end
local function view(m,e)
    assert(m==ISWorldMap_instance and m:isVisible()==true and e.isDirty()==false)
    local a=m.mapAPI
    local api=a:getSymbolsAPIv2()
    assert(api and api==e._resolveMapSymbolsAPI(m))
    local v={map=m,api=api,mapAPI=a,count=api:getSymbolCount(),revision=e.getSyncRevision(),
        zoom=a:getZoomF(),cx=a:getCenterWorldX(),cy=a:getCenterWorldY(),
        width=m.width,height=m.height,iso=m.isometric==true,tracker=e._tracker}
    v.generation=e._tracker:getGeneration()
    assert(finite(v.generation) and finite(v.count) and v.count>=0 and v.count==math.floor(v.count))
    assert(finite(v.revision) and finite(v.zoom) and finite(v.cx) and finite(v.cy))
    assert(finite(v.width) and finite(v.height) and v.width>0 and v.height>0)
    return v
end
local function current(j)
    local v=view(j.map,j.engine)
    local moved=false
    for k,x in pairs(j.view) do
        if v[k]~=x then
            if not j.done or not (k=="cx" or k=="cy" or k=="zoom" or k=="width" or k=="height" or k=="iso") then return false end
            moved=true
        end
    end
    if moved then
        j.view=v
        j.epoch=(j.epoch or 0)+1
        j.quiet,j.cursor,j.priority=0,1,nil
        j.stats.viewChanged=true
    end
    return true
end
local function protection(s)
    local user,shared=s:isUserDefined(),s:isShared()
    if type(user)~="boolean" or type(shared)~="boolean" then return "unknownProtection" end
    if shared then return "shared" end
    if user then return "personal" end
    return "public"
end
local function nonblank(s)
    return type(s)=="string" and #s<=4096 and s:find("%S") and not s:find("^[%?%s]+$")
end
local function excluded(j,s)
    local v=j.view
    local ok,guard=pcall(protection,s)
    if not ok then return "unknownProtection" end
    if guard~="public" then return guard end
    local denied=v.tracker.diagnosticExclusions
    if denied and denied[s]==v.api then return "unverified" end
    -- A native site keeps both game flags false even after a player renames
    -- it. Never ask the tracker for a fingerprint before this exclusion.
    local rec=j.engine._rewritesBySymbol and j.engine._rewritesBySymbol[s]
    local style=rec and rec.siteStyle
    if style and (style.personalNames or style.personalText) then return "personal" end
    if rec and j.engine._draftTranslations and j.engine._draftTranslations[rec.rewriteKey] then
        return "unverified"
    end
end
local function read(j,index)
    local v=j.view
    local s=assert(v.api:getSymbolByIndex(index))
    local why=excluded(j,s)
    if why then return nil,why end
    local text=s:isText()
    assert(type(text)=="boolean")
    if not text then return nil,"nonText" end

    -- A tracker hint can exclude drafts, personal CML labels and stale
    -- wrappers. Only a verified provider can grant managed attribution.
    local tracker=v.tracker
    local provider="vector_packs"
    local uid,failed=tracker:verifiedSource(v.api,s,provider)
    if not failed and uid==nil and tracker:hasRecord(v.api,s) then
        provider="cml_catalog"
        uid,failed=tracker:verifiedSource(v.api,s,provider)
    end
    if failed then return nil,"unverified" end
    if uid==nil and tracker:hasRecord(v.api,s) then return nil,"unverified" end
    if uid~=nil then assert(failed==false and nonblank(uid)) end
    local key,translated=s:getUntranslatedText(),s:getTranslatedText()
    assert((key==nil or type(key)=="string") and (translated==nil or type(translated)=="string"))
    local name=translated
    if name==nil or name=="" then name=key end
    assert(nonblank(name))
    local x,y,layer=s:getWorldX(),s:getWorldY(),s:getLayerID()
    local rot,scale,lo,hi=s:getRotation(),s:getScale(),s:getMinZoom(),s:getMaxZoom()
    local visible=s:isVisible()
    assert(finite(x) and finite(y) and type(layer)=="string" and #layer<=256)
    assert(finite(rot) and finite(scale) and finite(lo) and finite(hi) and type(visible)=="boolean")
    if lo<0 then lo=0 end
    if hi<0 then hi=24 end
    assert(lo<=hi)
    local r={index=index,text=name,x=x,y=y,layer=layer,rotation=rot,scale=scale,
        minZoom=lo,maxZoom=hi,userDefined=false,isShared=false,visible=visible,
        sourceKind="externalUnknown",confidence="unknown",boundsQuality="unavailable"}
    if uid then
        r.uid,r.providerId,r.sourceKind,r.confidence=uid,provider,"managed","verified"
    elseif x==math.floor(x) and y==math.floor(y) then
        local site=(j.engine.vanillaSites or {})[tostring(x).."_"..tostring(y)]
        local plain=key==nil or key==""
        if site and site.layerID==layer and site.sourceKey==(plain and name or key)
                and (site.plain==true)==plain then
            r.sourceKind,r.confidence="vanillaCandidate","candidate"
        end
    end
    return r,nil,s
end

-- Display geometry is map-local and may differ from actual painted pixels
-- (perspective, line layout, overlays and outlines). Report estimates only.
local function bounds(v,r,s)
    local x,y,right,bottom=MapText.bounds(v.map,s)
    local projected=x~=nil
    local w,h
    if projected then
        w,h=right-x,bottom-y
    else
        if not r.visible or v.zoom<r.minZoom or v.zoom>r.maxZoom then return nil,"hidden" end
        x,y,w,h=s:getDisplayX(),s:getDisplayY(),s:getDisplayWidth(),s:getDisplayHeight()
    end
    assert(finite(x) and finite(y) and finite(w) and finite(h) and w>0 and h>0)
    if not projected and r.rotation~=0 then
        local ax,ay=s:getAnchorX(),s:getAnchorY()
        assert(finite(ax) and finite(ay) and ax>=0 and ax<=1 and ay>=0 and ay<=1)
        local a=r.rotation*math.pi/180
        local c,t=math.cos(a),math.sin(a)
        local dx,dy=(0.5-ax)*w,(0.5-ay)*h
        local cx,cy=x+ax*w+dx*c-dy*t,y+ay*h+dx*t+dy*c
        w,h=math.abs(c)*w+math.abs(t)*h,math.abs(t)*w+math.abs(c)*h
        x,y=cx-w/2,cy-h/2
    end
    local l,top,right,bottom=math.max(0,x),math.max(0,y),math.min(v.width,x+w),math.min(v.height,y+h)
    if l>=right or top>=bottom then return nil,"offscreen" end
    local box={x=l,y=top,right=right,bottom=bottom,x1=math.floor(l/CELL),y1=math.floor(top/CELL),
        x2=math.ceil(right/CELL)-1,y2=math.ceil(bottom/CELL)-1}
    assert((box.x2-box.x1+1)*(box.y2-box.y1+1)<=64)
    return box
end
local function add(j,index)
    local ok,r,why,s=pcall(read,j,index)
    local stats=j.stats
    stats.scanned=stats.scanned+1
    if not ok then why="readErrors";r=nil end
    if not r then
        stats[why]=stats[why]+1
        if why=="unknownProtection" or why=="readErrors" or why=="unverified" then stats.complete=false end
        return
    end
    local valid,box,skip=pcall(bounds,j.view,r,s)
    if not valid then
        stats.boundsErrors=stats.boundsErrors+1
        stats.complete=false
    elseif not box then
        stats[skip]=stats[skip]+1
    else
        r.boundsQuality="estimated"
        box.row=r
        stats.onScreen=stats.onScreen+1
        for x=box.x1,box.x2 do
            for y=box.y1,box.y2 do
                local key=x.."/"..y
                local cell=j.grid[key]
                if not cell then
                    cell={x=x,y=y,items={}}
                    j.grid[key]=cell
                    j.cells[#j.cells+1]=cell
                end
                cell.items[#cell.items+1]=box
            end
        end
    end
    stats[r.sourceKind]=stats[r.sourceKind]+1
    j.rows[#j.rows+1]=r
    stats.publicRows=#j.rows
end
local function hitVisible(j,row)
    if j.filter=="all" then return true end
    if j.filter=="ignored" then return row.ignored==true end
    if j.filter=="same" then return row.exact==true and not row.ignored end
    return not row.ignored
end
local function hitList(j)
    local list={}
    for _,row in ipairs(j.hits) do if hitVisible(j,row) then list[#list+1]=row end end
    return list
end
local function updateStats(j)
    local pending,ignored=0,0
    for _,row in ipairs(j.hits) do
        if row.ignored then ignored=ignored+1 else pending=pending+1 end
    end
    j.stats.pending,j.stats.ignored=pending,ignored
    j.stats.stored=j.ignore.disk and j.ignore.disk.count or 0
    j.stats.listed=#hitList(j)
end
local function compare(j,cell,a,b)
    -- Multi-cell boxes meet once in the top-left common cell.
    if cell.x~=math.max(a.x1,b.x1) or cell.y~=math.max(a.y1,b.y1) then return end
    local st=j.stats
    st.compared=st.compared+1
    if a.right<=b.x or b.right<=a.x or a.bottom<=b.y or b.bottom<=a.y then return end
    local p,q=a.row,b.row
    if p.minZoom>q.maxZoom or q.minZoom>p.maxZoom then return end
    local exact=p.x==q.x and p.y==q.y and p.text==q.text
    st.overlaps=st.overlaps+1
    if exact then st.exact=st.exact+1 end
    if #j.hits<j.maxOverlaps then
        -- A wrapper's ordinal and the engine's sync counter can change when an
        -- unrelated pack reloads. For verified owners the UID plus the content
        -- fingerprint is stable across that reload, and a changed mark expires.
        local function endpoint(r)
            if r.sourceKind=="managed" then return Ignore.endpoint(j.ignore,r,r,r.uid,r.providerId) end
            return Ignore.endpoint(j.ignore,r,r,tostring(r.index),j.view.revision)
        end
        local epA,epB=endpoint(p),endpoint(q)
        local pair,kind=Ignore.key(j.ignore,epA,epB,exact,j.view)
        j.hits[#j.hits+1]={a=p,b=q,exact=exact,id=pair,ignoreKind=kind,
            ignored=Ignore.ignored(j.ignore,pair,kind)}
        updateStats(j)
    else st.listTruncated=true end
end
local function advance(j)
    local st=j.stats
    if st.scanned<j.n then
        for i=st.scanned,math.min(j.n,st.scanned+j.reads)-1 do add(j,i) end
        if st.scanned<j.n then return false end
    end
    -- Charge repeated grid encounters and cell transitions too, so neither
    -- huge stacks nor thousands of sparse cells monopolize a frame.
    for k=1,j.work do
        local cell=j.cells[j.cell]
        if not cell then return true end
        local items=cell.items
        if j.i>=#items then
            j.cell,j.i,j.k=j.cell+1,1,2
        elseif j.k>#items then
            j.i,j.k=j.i+1,j.i+2
        else
            if st.candidates>=j.maxPairs then
                st.pairsTruncated,st.complete=true,false
                return true
            end
            st.candidates=st.candidates+1
            compare(j,cell,items[j.i],items[j.k])
            j.k=j.k+1
        end
    end
    return false
end
local function fresh(j,row,background)
    local now,_,wrapper=read(j,row.index)
    assert(now)
    if not background then j.displayed[row.index]=wrapper end
    for k,v in pairs(row) do
        if k~="boundsQuality" then assert(now[k]==v) end
    end
    return copy(row),wrapper
end
-- Only inspect rows that passed the original public-text scan. Recheck
-- protections before reading any text or geometry, including off-page pairs.
local function geometry(j,row)
    local _,s=fresh(j,row,true)
    local ok,box=pcall(bounds,j.view,row,s)
    if not ok then return nil,"NoBounds" end
    if not box then return nil,"Outside" end
    return box
end
local function checkPair(j,r)
    local a,why=geometry(j,r.a)
    local b,other=geometry(j,r.b)
    local state=why or other
    if a and b and (a.right<=b.x or b.right<=a.x or a.bottom<=b.y or b.bottom<=a.y) then state="Separated" end
    r.epoch,r.state,r.boxA,r.boxB=j.epoch,state,a,b
end
local function review(j,group,index)
    if j.quiet<3 then j.quiet=j.quiet+1;return nil,nil,true,"Checking" end
    local row=group=="overlaps" and hitList(j)[index] or nil
    local changed=false
    if row and (row.epoch~=j.epoch or j.priority~=row) then
        checkPair(j,row)
        j.priority=row
        changed=true
    end
    if j.cursor then
        for n=1,4 do
            local r=j.hits[j.cursor]
            if not r then j.cursor=nil;break end
            if r.epoch~=j.epoch then checkPair(j,r);changed=true end
            j.cursor=j.cursor+1
        end
    end
    if row then return row.boxA and copy(row.boxA),row.boxB and copy(row.boxB),changed,row.state end
    if group=="symbols" and j.rows[index] then
        if j.priority~=j.rows[index] then
            j.priority=j.rows[index]
            j.single=geometry(j,j.priority)
        end
        return j.single and copy(j.single),nil,changed
    end
    return nil,nil,changed
end
local function page(j,group,n,size)
    j.displayed,j.group,j.number,j.size={},group,n,size
    local list=group=="symbols" and j.rows or hitList(j)
    local out={}
    for i=(n-1)*size+1,math.min(n*size,#list) do
        local r=list[i]
        if group=="symbols" then out[#out+1]=fresh(j,r)
        else
            local ma=r.a.sourceKind=="managed" and (r.a.providerId=="cml_catalog" and "catalog" or r.a.providerId=="vector_packs" and "pack" or nil)
            local mb=r.b.sourceKind=="managed" and (r.b.providerId=="cml_catalog" and "catalog" or r.b.providerId=="vector_packs" and "pack" or nil)
            out[#out+1]={a=fresh(j,r.a),b=fresh(j,r.b),exact=r.exact,id=r.id,ignored=r.ignored,
                ignoreKind=r.ignoreKind,manageA=ma,manageB=mb,
                status=(r.epoch~=j.epoch and "Checking" or r.state)}
        end
    end
    return out,#list
end
-- Only the last displayed UI page needs per-frame checks. Never expose
-- wrappers in public rows or read text, positions or fingerprints here.
local function visiblePage(j,group,n,size)
    if group~=j.group or n~=j.number or size~=j.size or size>12 then return false end
    for index,s in pairs(j.displayed) do
        if j.view.api:getSymbolByIndex(index)~=s or excluded(j,s) then return false end
    end
    return true
end
local function make(map,engine,opts)
    local v=view(map,engine)
    local count=math.min(v.count,limit(opts.maxSymbols,5000,10000))
    local j={quiet=3,map=map,engine=engine,view=v,n=count,rows={},hits={},filter="pending",
        ignore=Ignore.open(map,v),cells={},grid={},cell=1,i=1,k=2,
        reads=limit(opts.readsPerStep,48,128),work=limit(opts.pairsPerStep,256,1024),
        maxPairs=limit(opts.maxPairs,20000,100000),maxOverlaps=limit(opts.maxOverlaps,200,1000),
        stats={total=v.count,scanned=0,personal=0,shared=0,unknownProtection=0,unverified=0,
            nonText=0,readErrors=0,boundsErrors=0,hidden=0,offscreen=0,onScreen=0,
            publicRows=0,managed=0,vanillaCandidate=0,externalUnknown=0,
            candidates=0,compared=0,overlaps=0,exact=0,listed=0,pending=0,ignored=0,stored=0,
            symbolsTruncated=count<v.count,pairsTruncated=false,listTruncated=false,complete=count==v.count}}
    updateStats(j)
    local job={}
    local reason
    local function stop(why)
        j=nil
        reason=reason or why
        return "cancelled",reason
    end
    local function valid()
        if not j then return false end
        local ok,same=pcall(current,j)
        if not ok or not same then stop("stale");return false end
        return true
    end
    function job:isCurrent(group,n,size)
        if not valid() then return false end
        if not group or group=="summary" then return true end
        local ok,freshPage=pcall(visiblePage,j,group,n,size)
        if not ok or not freshPage then stop("stale");return false end
        return true
    end
    -- A camera event can arrive after update but before map render.
    function job:canDraw()
        return j and j.quiet>=3 and (not j.epoch or j.reviewedEpoch==j.epoch)
    end
    function job:review(group,index)
        if not valid() or not j.done then return nil,nil,false,"Stale" end
        local ok,a,b,changed,state=pcall(review,j,group,index)
        if not ok then stop("stale");return nil,nil,false,"Stale" end
        if state~="Checking" then j.reviewedEpoch=j.epoch end
        return a,b,changed,state,j.stats.viewChanged
    end
    function job:status(index)
        local r=j and j.done and hitList(j)[index]
        if r then return r.epoch~=j.epoch and "Checking" or r.state end
    end
    function job:setFilter(value)
        if not valid() or (value~="pending" and value~="ignored" and value~="all" and value~="same") then return false,"invalid" end
        j.filter=value;updateStats(j);return true,copy(j.stats)
    end
    -- Even a click in the same frame as the review can be stale. Never use
    -- cached rectangles as authorization to change a preference or an owner.
    local function recheck(row)
        if j.quiet<3 then return false,"Checking" end
        if not pcall(checkPair,j,row) then stop("stale");return false,"Stale" end
        if row.state then return false,row.state end
        return true
    end
    function job:setIgnored(index,value)
        if not valid() or not j.done then return false,"Stale" end
        local row=hitList(j)[index]
        if not row then return false,"Unavailable" end
        if value then
            local ok,state=recheck(row)
            if not ok then return false,state end
        end
        local ok,why=Ignore.set(j.ignore,row.id,row.ignoreKind,value==true)
        if not ok then return false,why end
        row.ignored=value==true;updateStats(j);return true,copy(j.stats)
    end
    function job:manage(index,side,action)
        if not valid() or not j.done then return false,"Stale" end
        local row=hitList(j)[index]
        local target=row and (side=="a" and row.a or side=="b" and row.b)
        if not target or target.sourceKind~="managed" or (action~="edit" and action~="hide") then return false,"Unavailable" end
        local checked,why=recheck(row)
        if not checked then return false,why end
        local owner=j.map
        local source=target.providerId=="cml_catalog" and "catalog" or target.providerId=="vector_packs" and "pack"
        if source=="catalog" then
            local resolved=target.uid and PersonalEditor.resolveUID(target.uid)
            if not resolved then return false,"Unavailable" end
            if action=="hide" then
                local Visibility=require("CML_Visibility")
                if not Visibility.setHidden(resolved.scope,resolved.id,resolved.key,true) then return false,"Failed" end
                local ok=Engine.sync(owner)
                stop("cancelled")
                if not ok then return false,"Failed" end
                return true
            end
            local Debug=CustomMapLabels and CustomMapLabels.DebugTool
            if not Debug or not Debug.openModLabelWorkbench then return false,"Unavailable" end
            local win=Debug.openModLabelWorkbench(owner,resolved.x,resolved.y,true)
            if not win or not win.openPersonalTarget then return false,"Unavailable" end
            if not win:openPersonalTarget(resolved.scope,resolved.id,resolved.key) then return false,"Unavailable" end
            stop("cancelled");return true
        elseif source=="pack" and action=="edit" then
            local P=CustomMapLabels and CustomMapLabels.PackManagerUI
            local packId=target.uid and target.uid:match("^([^/]+)/[^/]+/[^/]+$")
            if P and P.open and packId then
                -- Opening the manager closes this window synchronously.
                local win=P.open(owner)
                if win and win.refreshData then
                    win:refreshData(packId)
                    if win.selectedPackId==packId then stop("cancelled");return true end
                end
            end
        end
        return false,"Unavailable"
    end
    function job:clearIgnored()
        if not valid() then return false,"Stale" end
        local ok,why=Ignore.clear(j.ignore)
        if not ok then return false,why end
        for _,row in ipairs(j.hits) do row.ignored=false end
        updateStats(j);return true,copy(j.stats)
    end
    function job:cancel() return stop("cancelled") end
    function job:step()
        if not valid() then return "cancelled",reason end
        if not j.done then
            local ok,done=pcall(advance,j)
            if not ok then return stop("failed") end
            if not valid() then return "cancelled",reason end
            if done then j.done=true;j.grid,j.cells=nil,nil end
        end
        return j.done and "done" or "running",copy(j.stats)
    end
    function job:page(group,n,size)
        if not valid() then return nil,reason end
        if not j.done then return nil,"pending" end
        n,size=n or 1,size or 20
        if (group~="symbols" and group~="overlaps") or not finite(n) or n<1 or n~=math.floor(n)
            or not finite(size) or size<1 or size>32 or size~=math.floor(size) then return nil,"invalid" end
        local ok,rows,total=pcall(page,j,group,n,size)
        if not ok or not valid() then stop("stale");return nil,reason end
        return rows,total
    end
    return job
end
function D.start(map,engine,opts)
    local ok,job=pcall(make,map,engine,opts or {})
    if ok then return job end
    return nil,"unavailable"
end
return D
