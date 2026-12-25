-- World-space canvas sharing. Selection snapshots use the same ordered ops as symbols.
local Json=require("CML_Json")
local Model=require("CML_CanvasModel")
local Geometry=require("CML_CanvasGeometry")
local Stroke=require("CML_CanvasStroke")
local Pack=require("CML_PackExporter")
local Export={FORMAT="CML_CANVAS_SHARE_V1",FORMAT_V2="CML_CANVAS_SHARE_V2",FORMAT_V3="CML_CANVAS_SHARE_V3",FORMAT_V4="CML_CANVAS_SHARE_V4",FORMAT_V5="CML_CANVAS_SHARE_V5",MAX_CHARS=2*1024*1024,MAX_DEPTH=14}
-- Selection classification can compare every boundary edge with every other
-- edge for closed objects. Keep the operation bounded so malformed or
-- adversarial 64-op selections fail closed instead of freezing the UI.
local MAX_SELECTION_WORK=500000
local LIMIT_KEY="UI_CML_CanvasShareUI_Complex"
local EPS=1e-9
local function corners(r)
    return {{x=r.x1,y=r.y1},{x=r.x2,y=r.y1},{x=r.x2,y=r.y2},{x=r.x1,y=r.y2}}
end
local function selection(region,opts)
    if opts.fullMap==true then return {fullMap=true} end
    if type(region)~="table" then return nil,"invalid region" end
    if region.fullMap==true or region.kind=="full" then return {fullMap=true} end
    local raw=region.ops or (region.kind and {region} or region)
    if type(raw)~="table" or #raw==0 or #raw>Pack.MAX_OPS then return nil,"invalid op count" end
    for k in pairs(raw) do
        if type(k)~="number" or k<1 or k>#raw or k~=math.floor(k) then return nil,"invalid selection list" end
    end
    local s={ops={},edges={},rings={},work=0}
    for i=1,#raw do
        local v=raw[i]
        if type(v)~="table" then return nil,"invalid selection op" end
        local mode=v.mode or (v==region and "add" or nil)
        local op,err
        if v.kind=="rect" then
            local r=v.rect or v
            if type(r)~="table" or r.x1==r.x2 or r.y1==r.y2 then return nil,"invalid selection rectangle" end
            op,err=Pack.makeRectOp(mode,r.x1,r.y1,r.x2,r.y2)
        elseif v.kind=="poly" or v.kind=="polygon" then
            op,err=Pack.makePolyOp(mode,v.points)
        end
        if not op then return nil,err or "invalid selection op" end
        s.ops[i]=op
        local ring={area=0}
        local p=op.points or corners(op.rect)
        for j=1,#p do
            local a,b=p[j],p[j%#p+1]
            local e={a=a,b=b,owner=i}
            ring.area=ring.area+(a.x-p[1].x)*(b.y-p[1].y)-(b.x-p[1].x)*(a.y-p[1].y)
            ring[j]=e
            s.edges[#s.edges+1]=e
        end
        s.rings[i]=ring
    end
    return s
end
local function charge(s,n)
    s.work=s.work+n
    return s.work<=MAX_SELECTION_WORK
end
local function cut(ts,t)
    if t>=-EPS and t<=1+EPS then ts[#ts+1]=math.max(0,math.min(1,t)) end
end
-- Split at proper intersections, shared endpoints and both ends of collinear overlaps.
local function split(ts,a,b,c,d)
    local dx,dy=b.x-a.x,b.y-a.y
    local ex,ey=d.x-c.x,d.y-c.y
    local ux,uy=c.x-a.x,c.y-a.y
    local det=dx*ey-dy*ex
    if det~=0 then
        local u=(ux*dy-uy*dx)/det
        if u>=-EPS and u<=1+EPS then cut(ts,(ux*ey-uy*ex)/det) end
    elseif math.abs(ux*dy-uy*dx)<=EPS then
        local len=dx*dx+dy*dy
        if len>0 then
            cut(ts,(ux*dx+uy*dy)/len)
            cut(ts,((d.x-a.x)*dx+(d.y-a.y)*dy)/len)
        end
    end
end
local function visit(ts,a,b,probe)
    ts=Stroke.sortedCuts(ts)
    local dx,dy=b.x-a.x,b.y-a.y
    local prev
    for _,t in ipairs(ts) do
        if not prev or t>prev then
            if prev then
                local mid=(prev+t)/2
                if probe(a.x+mid*dx,a.y+mid*dy,true) then return true end
            end
            if probe(a.x+t*dx,a.y+t*dy,false) then return true end
            prev=t
        end
    end
end
-- An open boundary interval has no vertices or transverse intersections. Use
-- winding to evaluate both adjacent faces, including coincident add/sub edges.
local function sides(s,x,y,dx,dy)
    local left,right=false,false
    for i,op in ipairs(s.ops) do
        if Pack.opContainsPoint(op,x,y) then
            local ring=s.rings[i]
            local side
            for _,e in ipairs(ring) do
                local a,b=e.a,e.b
                if Geometry.distanceToSegment2(x,y,a.x,a.y,b.x,b.y)<=EPS*EPS then
                    side=((b.x-a.x)*dx+(b.y-a.y)*dy)*ring.area>0
                    break
                end
            end
            if side~=false then left=op.mode=="add" end
            if side~=true then right=op.mode=="add" end
        end
    end
    return left,right
end
local function ellipseCuts(ts,a,b,cx,cy,rx,ry)
    local x,y=(a.x-cx)/rx,(a.y-cy)/ry
    local dx,dy=(b.x-a.x)/rx,(b.y-a.y)/ry
    local len=dx*dx+dy*dy
    local t=-(x*dx+y*dy)/len
    local h=1-(x+t*dx)^2-(y+t*dy)^2
    if h>=-EPS then
        local dt=math.sqrt(math.max(0,h)/len)
        cut(ts,t-dt);cut(ts,t+dt)
    end
end
local function classify(item,s)
    if s.fullMap then return "included" end
    if not charge(s,#s.edges) then return nil,LIMIT_KEY end
    if item.leader then
        -- Classify the entire connector. Export the original editable note,
        -- even when both anchors are outside and only its middle crosses.
        item={kind="polyline",points=Geometry.leaderPoints(item)}
    elseif item.kind=="text" or item.kind=="note" or item.kind=="icon" then
        return Pack.containsPoint(s.ops,item.x,item.y) and "included" or "excluded"
    end
    local x1,y1,x2,y2=Geometry.bounds(item)
    local edges={}
    if not charge(s,#s.edges) then return nil,LIMIT_KEY end
    for _,e in ipairs(s.edges) do
        local a,b=e.a,e.b
        if math.max(a.x,b.x)>=x1-Pack.BOUNDARY_EPS and math.min(a.x,b.x)<=x2+Pack.BOUNDARY_EPS
            and math.max(a.y,b.y)>=y1-Pack.BOUNDARY_EPS and math.min(a.y,b.y)<=y2+Pack.BOUNDARY_EPS then
            edges[#edges+1]=e
        end
    end
    if #edges==0 then
        local anchor=item.points and item.points[1]
        local x,y=item.cx or item.x1 or anchor.x,item.cy or item.y1 or anchor.y
        return Pack.containsPoint(s.ops,x,y) and "included" or "excluded"
    end
    local first
    local function probe(x,y)
        -- Return true to stop visit immediately. inspect discards the whole
        -- report if a nested probe exhausted the shared budget.
        if not charge(s,#s.edges) then return true end
        local hit=Pack.containsPoint(s.ops,x,y)
        if first==nil then first=hit end
        return first~=hit
    end
    local oval=item.kind=="ellipse" or item.kind=="circle"
    local closed=item.kind=="rect" or item.kind=="polygon"
    local p=item.kind=="rect" and corners(item) or item.points
    local faceShape=item.kind=="polygon" and {kind="polygon",points=p} or item
    local rx,ry=item.r or item.rx,item.r or item.ry
    if oval then
        probe(item.cx,item.cy)
    else
        local function crosses(path)
            for i=1,closed and #path or #path-1 do
                local a,b=path[i],path[i%#path+1]
                local ts={0,1}
                if not charge(s,#edges) then return true end
                for _,e in ipairs(edges) do split(ts,a,b,e.a,e.b) end
                if visit(ts,a,b,probe) then return true end
            end
        end
        probe(p[1].x,p[1].y)
        if crosses(p) then return "crossed" end
        if item.kind=="freehand" then
            -- Smoothing stays within the raw bounds but can cut across holes.
            local rendered=Geometry.smoothedPoints(item)
            if rendered~=p and crosses(rendered) then return "crossed" end
        end
    end
    -- A selection island or hole can lie entirely inside a face. Every change
    -- there borders a selection edge. Ellipse contacts are solved analytically.
    if closed or oval then
        -- Reserve all ring/ring and ring/object splits before walking faces.
        if not charge(s,#edges*(#edges+(oval and 1 or #p))) then return nil,LIMIT_KEY end
        for _,e in ipairs(edges) do
            local a,b=e.a,e.b
            local ts={0,1}
            for _,f in ipairs(edges) do
                if e.owner~=f.owner then split(ts,a,b,f.a,f.b) end
            end
            if oval then ellipseCuts(ts,a,b,item.cx,item.cy,rx,ry)
            else
                for i=1,#p do split(ts,a,b,p[i],p[i%#p+1]) end
            end
            local function face(x,y,interval)
                if oval then
                    local q=((x-item.cx)/rx)^2+((y-item.cy)/ry)^2
                    if q>1+EPS then return false end
                    if q>=1 then return probe(x,y) end
                else
                    -- Object boundary points have already been visited above.
                    if not charge(s,2*#p) then return true end
                    if not Geometry.contains(faceShape,x,y,0) then return false end
                    for i=1,#p do
                        local u,v=p[i],p[i%#p+1]
                        if Geometry.distanceToSegment2(x,y,u.x,u.y,v.x,v.y)<=EPS*EPS then return false end
                    end
                end
                if probe(x,y) then return true end
                if interval then
                    if not charge(s,2*#s.edges) then return true end
                    local l,r=sides(s,x,y,b.x-a.x,b.y-a.y)
                    return l~=first or r~=first
                end
            end
            if visit(ts,a,b,face) then return "crossed" end
        end
    end
    return first and "included" or "excluded"
end
-- Accept the existing array and boolean-set forms without scanning the whole
-- list for each miss. Never mutate the caller's selection or crossing choices.
local function membership(ids)
    local set={}
    if type(ids)=="table" then
        for key,value in pairs(ids) do
            if type(key)=="string" and value==true then set[key]=true end
        end
        for _,value in ipairs(ids) do if type(value)=="string" then set[value]=true end end
    end
    return set
end
-- A completion can relax only the geometric region. An unapproved
-- crossing blocks the group even if every other member is eligible.
local function completeSelection(doc,report,choices)
    local byId,picked,ordered={},{},{}
    report.groups={}
    for _,item in ipairs(report.selected) do
        local id=item.groupId
        if id then picked[item.id]=true end
        if id and not byId[id] then
            local group={id=id,selected=0,total=0,outside=0,reasons={},anchor=item.id}
            byId[id]=group;ordered[#ordered+1]=group
        end
    end
    if #ordered==0 then return end
    for _,item in ipairs(doc.items) do
        local group=byId[item.groupId]
        if group then
            group.total=group.total+1
            if picked[item.id] then group.selected=group.selected+1
            else
                local reason=report.reasonById[item.id] or "crossing"
                if reason=="region" then group.outside=group.outside+1
                else group.blocked=true;group.reasons[reason]=true end
            end
        end
    end
    local added=false
    for _,group in ipairs(ordered) do
        if group.total>1 then
            report.groups[#report.groups+1]=group
            group.canComplete=group.outside>0 and not group.blocked
            if group.canComplete and type(choices)=="table" and choices[group.id]==true then
                group.completed=true;group.selected=group.total;added=true
            end
        end
    end
    if not added then return end
    -- Preserve drawing order, including members earlier than their anchor.
    for _,item in ipairs(report.selected) do picked[item.id]=true end
    report.selected={}
    local excluded={}
    for _,item in ipairs(doc.items) do
        local group=byId[item.groupId]
        if report.reasonById[item.id]=="region" and group and group.completed then
            report.reasonById[item.id]=nil
            report.excludedReasons.region=report.excludedReasons.region-1
            local counts=report.layers[item.layerId or "default"]
            counts.excluded=counts.excluded-1;counts.selected=counts.selected+1
            counts.included=counts.included+1
            report.included[#report.included+1]=item
            picked[item.id]=true
        end
        if picked[item.id] then report.selected[#report.selected+1]=item end
        if report.reasonById[item.id] then excluded[#excluded+1]=item end
    end
    report.excluded=excluded
end
-- The three geometric groups are disjoint. selected is the ordered write list.
function Export.inspect(doc,region,opts)
    opts=opts or {}
    local valid,err=Model.validate(doc)
    if not valid then return nil,err end
    local s,e=selection(region,opts)
    if not s then return nil,e end
    local layers,items,crossing=membership(opts.layerIds),membership(opts.itemIds),membership(opts.includeCrossing)
    local report={included={},crossed={},excluded={},selected={},sourceRevision=doc.revision or 0,
        excludedReasons={hidden=0,layer=0,item=0,area=0,region=0},reasonById={},
        region={fullMap=s.fullMap,ops=s.ops},layers={}}
    local hidden={}
    for _,layer in ipairs(doc.layers or {}) do hidden[layer.id]=layer.visible==false end
    for _,item in ipairs(doc.items) do
        local id=item.layerId or "default"
        local visible=not hidden[id] and item.visible~=false and item.hidden~=true and not (item.style and item.style.visible==false)
        local reason
        if not visible and opts.includeHidden~=true then reason="hidden"
        elseif (opts.layerId and opts.layerId~=id) or (opts.layerIds~=nil and not layers[id]) then reason="layer"
        elseif opts.itemIds~=nil and not items[item.id] then reason="item"
        elseif opts.areaIds~=nil and (type(opts.areaIds)~="table" or opts.areaIds[item.id]~=true) then reason="area" end
        local group,why="excluded"
        if not reason then
            group,why=classify(item,s)
            if not group or (s.work and s.work>MAX_SELECTION_WORK) then return nil,why or LIMIT_KEY end
            if group=="excluded" then reason="region" end
        end
        if reason then
            report.excludedReasons[reason]=report.excludedReasons[reason]+1
            report.reasonById[item.id]=reason
        end
        local list=report[group]
        list[#list+1]=item
        local counts=report.layers[id] or {included=0,crossed=0,excluded=0,selected=0}
        report.layers[id]=counts
        counts[group]=counts[group]+1
        if group=="included" or (group=="crossed" and (opts.includeCrossing==true or crossing[item.id])) then
            report.selected[#report.selected+1]=item
            counts.selected=counts.selected+1
        end
    end
    completeSelection(doc,report,opts.completeGroups)
    return report
end
local function remapId(id,seed,used)
    local base=seed.."_"..id
    if #base>96 then
        local hash=0
        for i=1,#base do hash=(hash*131+string.byte(base,i))%2147483647 end
        base=base:sub(1,80).."_"..tostring(hash)
    end
    local candidate,n=base,1
    while used[candidate] do
        n=n+1
        local suffix="_"..tostring(n)
        candidate=base:sub(1,96-#suffix)..suffix
    end
    used[candidate]=true
    return candidate
end
-- Group identity is local. A manifest references only portable IDs and
-- includes a group only if all its members survived every export filter.
function Export.completeGroups(doc,selected,mappings)
    local counts,byId,ordered={},{},{}
    for _,item in ipairs(doc.items) do
        local id=item.groupId
        if id then counts[id]=(counts[id] or 0)+1 end
    end
    for i,item in ipairs(selected) do
        local id=item.groupId
        if id then
            if not byId[id] then byId[id]=Json.array();ordered[#ordered+1]=id end
            local members=byId[id]
            members[#members+1]=mappings[i].id
        end
    end
    local groups=Json.array()
    for _,id in ipairs(ordered) do
        local members=byId[id]
        if #members>=2 and #members==counts[id] then
            groups[#groups+1]={id="g"..tostring(#groups+1),members=members}
        end
    end
    if #groups>0 then return groups end
end
-- Returns a standalone editable board and its preview. Pass report.source to
-- encode to keep incremental identity in the envelope, outside the board.
function Export.makeDocument(doc,region,opts)
    opts=opts or {}
    local report,err=Export.inspect(doc,region,opts)
    if not report then return nil,err end
    local seed=opts.idSeed or "copy"
    if type(seed)~="string" or #seed>96 or not seed:match("^[A-Za-z0-9_.:%-]+$") then return nil,"invalid id seed" end
    local out,e=Model.new(opts.boardId or remapId(doc.boardId,"export",{}))
    if not out then return nil,e end
    local source={boardId=doc.boardId,revision=report.sourceRevision,items=Json.array()}
    local used,needed={},{}
    for i,item in ipairs(report.selected) do
        local copy=Model.clone(item)
        copy.groupId,copy.locked=nil,nil
        copy.id=remapId(item.id,seed,used);copy.revision=i;copy.generation=nil
        needed[item.layerId or "default"]=true
        out.items[i]=copy
        source.items[i]={id=copy.id,sourceId=item.id,revision=item.revision or source.revision,generation=item.generation}
    end
    local layers=Json.array()
    for _,layer in ipairs(doc.layers or {}) do
        if needed[layer.id] then layers[#layers+1]=Model.clone(layer);needed[layer.id]=nil end
    end
    if needed.default or #layers==0 then table.insert(layers,1,out.layers[1]) end
    out.layers=layers
    out.revision=#out.items
    source.groups=Export.completeGroups(doc,report.selected,source.items)
    report.source=source
    local frozen,why=Model.freezeFonts(out)
    if not frozen then return nil,why end
    if frozen~=out then
        -- Retain the detached pre-freeze styles for the share window's
        -- in-place edit guard. They are never included in the envelope.
        report.followStyles={}
        for i,v in ipairs(out.items) do
            if frozen.items[i]~=v then report.followStyles[i]=v.style end
        end
    end
    return frozen,report
end
local function revision(n) return type(n)=="number" and n>=0 and n<=9007199254740990 and n==math.floor(n) end
local function validId(id) return type(id)=="string" and #id<=96 and id:match("^[A-Za-z0-9_.:%-]+$") end
local function dense(v,limit)
    if type(v)~="table" or v==Json.null or Json.getContainerType(v)=="object" or #v>limit then return false end
    local n=0
    for k in pairs(v) do
        if type(k)~="number" or k<1 or k>#v or k~=math.floor(k) then return false end
        n=n+1
    end
    return n==#v
end
local function validGroups(groups,doc)
    if not dense(groups,math.floor(#doc.items/2)) or #groups==0 then return false end
    local positions,seen,first={},{},0
    for i,item in ipairs(doc.items) do positions[item.id]=i end
    for i,g in ipairs(groups) do
        if type(g)~="table" or g.id~="g"..tostring(i) or not dense(g.members,#doc.items) or #g.members<2 then return false end
        for key in pairs(g) do if key~="id" and key~="members" then return false end end
        local last=0
        for j,id in ipairs(g.members) do
            local pos=positions[id]
            if not pos or seen[id] or pos<=last then return false end
            if j==1 then
                if pos<=first then return false end
                first=pos
            end
            seen[id]=true;last=pos
        end
    end
    return true
end
function Export.formatFor(version)
    if version==1 then return Export.FORMAT end
    if version==2 then return Export.FORMAT_V2 end
    if version==3 then return Export.FORMAT_V3 end
    if version==4 then return Export.FORMAT_V4 end
    if version==5 then return Export.FORMAT_V5 end
end
local function provenance(source,doc,strict)
    if source==nil then return nil end
    if type(source)~="table" or not validId(source.boardId) or not revision(source.revision)
        or type(source.items)~="table" or #source.items~=#doc.items then return nil,"invalid canvas source" end
    if strict then
        for k in pairs(source) do
            if k~="boardId" and k~="revision" and k~="items" then return nil,"invalid canvas source field" end
        end
        if not dense(source.items,Model.MAX_ITEMS) then return nil,"invalid canvas source list" end
    end
    local out={boardId=source.boardId,revision=source.revision,items=Json.array()}
    local seen={}
    for i,item in ipairs(doc.items) do
        local v=source.items[i]
        if type(v)~="table" or v.id~=item.id or not validId(v.sourceId) or seen[v.sourceId] or not revision(v.revision)
            or v.revision>source.revision or (v.generation~=nil and
                (not revision(v.generation) or v.generation<1 or v.generation>v.revision)) then
            return nil,"invalid canvas source mapping"
        end
        if strict then
            for k in pairs(v) do
                if k~="id" and k~="sourceId" and k~="generation" and k~="revision" then return nil,"invalid mapping field" end
            end
        end
        seen[v.sourceId]=true
        out.items[i]={id=v.id,sourceId=v.sourceId,revision=v.revision,generation=v.generation}
    end
    return out
end
-- Editor groups and item locks belong to the local board. Direct encodes
-- (including combined shares) must obey the same rule as scoped exports.
local function portable(doc)
    local copy
    for _,item in ipairs(doc.items) do
        if item.groupId~=nil or item.locked~=nil then
            copy=Model.clone(doc)
            for _,v in ipairs(copy.items) do v.groupId,v.locked=nil,nil end
            break
        end
    end
    for i,layer in ipairs(doc.layers or {}) do
        if layer.locked==true then
            copy=copy or Model.clone(doc)
            copy.layers[i].locked=false
        end
    end
    return copy or doc
end
-- Return the validated envelope alongside the bytes for combined shares.
-- Never decode a large document just to add the separate v1 pack string.
function Export.serialize(doc,source)
    local valid,dto=Model.serialize(doc);if not valid then return nil,dto end
    local info,why=provenance(source,doc);if why then return nil,why end
    local canvas=portable(dto)
    local groups=source and source.groups
    if groups~=nil and not validGroups(groups,canvas) then return nil,"invalid canvas groups" end
    -- Shares created by the current editor always use V5. Older envelopes
    -- remain readable through validateEnvelope/decode.
    local version=5
    local envelope={format=Export.formatFor(version),version=version,canvas=canvas,source=info,groups=groups}
    local ok,raw=pcall(Json.encode,envelope)
    if not ok or type(raw)~="string" or #raw>Export.MAX_CHARS then return nil,"cannot encode canvas share" end
    return raw,envelope
end
function Export.encode(doc,source)
    local raw,err=Export.serialize(doc,source)
    if not raw then return nil,err end
    return raw
end
-- Both wire readers enforce MAX_DEPTH while parsing. The size of the
-- standalone canvas envelope is checked even when a v1 pack travels with it.
function Export.validateEnvelope(doc,raw)
    if type(raw)~="string" or #raw>Export.MAX_CHARS or type(doc)~="table"
        or not doc.format or doc.format~=Export.formatFor(doc.version)
        or type(doc.canvas)~="table" then return nil,"invalid canvas share" end
    for key in pairs(doc) do
        if key~="format" and key~="version" and key~="canvas" and key~="source" and key~="groups" then return nil,"invalid canvas share" end
    end
    -- Private editor fields are always removed at the share boundary. This
    -- keeps forged group/lock metadata from leaking while accepting V5 shares.
    local canvas=portable(doc.canvas)
    local valid,err=Model.validateWire(canvas,true);if not valid then return nil,err end
    if doc.version~=math.max(doc.groups and 3 or 1,canvas.version) and doc.version<5 then
        return nil,"canvas version mismatch"
    end
    local info,why=provenance(doc.source,canvas,doc.version>=3);if why then return nil,why end
    if doc.groups~=nil then
        if not info or not validGroups(doc.groups,canvas) then return nil,"invalid canvas groups" end
        info.groups=doc.groups
    end
    return canvas,info
end
-- Returns canvas, source on success and nil, reason on failure.
function Export.decode(raw)
    if type(raw)~="string" or #raw>Export.MAX_CHARS then return nil,"invalid canvas share" end
    local ok,doc=pcall(Json.decode,raw,{maxDepth=Export.MAX_DEPTH,maxLength=Export.MAX_CHARS})
    if not ok then return nil,"invalid canvas share" end
    return Export.validateEnvelope(doc,raw)
end
return Export
