-- Conservative symbol merge planning for incremental pack exports.
-- This module is pure Lua and never mutates either input collection.
local Conflicts={}

Conflicts.ACTION_COEXIST="coexist"
Conflicts.ACTION_REPLACE="replace"
Conflicts.ACTION_SKIP="skip"

local function finite(n)
    return type(n)=="number" and n==n and n~=math.huge and n~=-math.huge
end

local function exportCoord(n)
    local scaled=n*100
    if scaled>=0 then return math.floor(scaled+0.5) end
    return math.ceil(scaled-0.5)
end

local function textLayer(item)
    if type(item.layerID)=="string" and item.layerID~="" then return item.layerID end
    return "text-note"
end

function Conflicts.payloadKey(item)
    if type(item)~="table" then return nil end
    if item.kind=="text" and type(item.text)=="string" and item.text~="" then
        return "text\0"..item.text.."\0"..textLayer(item)
    end
    if item.kind=="texture" and type(item.symbolId)=="string" and item.symbolId~="" then
        return "texture\0"..item.symbolId
    end
end

function Conflicts.samePayload(a,b)
    local ka,kb=Conflicts.payloadKey(a),Conflicts.payloadKey(b)
    return ka~=nil and ka==kb
end

local function fieldKey(item,side,opts)
    local sideKey=opts and opts[side=="base" and "baseSourceKey" or "playerSourceKey"]
    if (type(sideKey)=="string" and sideKey~="") or type(sideKey)=="number" then return tostring(sideKey) end
    local getter=opts and (opts.sourceKey or opts.getSourceKey)
    if type(getter)=="function" then
        local ok,v=pcall(getter,item,side)
        if ok and (type(v)=="string" or type(v)=="number") and tostring(v)~="" then return tostring(v) end
    end
    if type(item)~="table" then return nil end
    local keys={"sourceKey","originKey","sourceId","originId","provenanceKey","provenance"}
    for _,k in ipairs(keys) do
        local v=item[k]
        if type(v)=="string" or type(v)=="number" then
            if tostring(v)~="" then return tostring(v) end
        elseif type(v)=="table" then
            local nested=v.key or v.id or v.sourceKey or v.originKey
            if type(nested)=="string" or type(nested)=="number" then
                if tostring(nested)~="" then return tostring(nested) end
            end
        end
    end
end

local function regionKey(item,opts,side)
    local fixed=opts and opts[side=="base" and "baseRegionId" or "playerRegionId"]
    if (type(fixed)=="string" and fixed~="") or type(fixed)=="number" then return tostring(fixed) end
    local getter=opts and (opts.regionKey or opts.getRegionKey)
    if type(getter)=="function" then
        local ok,v=pcall(getter,item,side)
        if ok and (type(v)=="string" or type(v)=="number") and tostring(v)~="" then return tostring(v) end
    end
    if type(item)~="table" then return nil end
    for _,k in ipairs({"regionId","regionID","targetRegionId","areaId"}) do
        local v=item[k]
        if type(v)=="string" or type(v)=="number" then
            if tostring(v)~="" then return tostring(v) end
        end
    end
end

local function locked(item)
    if type(item)~="table" then return false end
    return item.locked==true or item.readOnly==true or item.readonly==true
        or item.canClientModify==false or item.lockedBy~=nil
end

local function explicitSourceRelation(base,player,opts)
    local bs,ps=fieldKey(base,"base",opts),fieldKey(player,"player",opts)
    if bs==nil and ps==nil then return true,nil,false end
    if bs==nil or ps==nil then return false,"source_unproven" end
    if bs~=ps then return false,"source_mismatch" end
    return true,nil,true
end

local function explicitRegionRelation(base,player,opts)
    local br,pr=regionKey(base,opts,"base"),regionKey(player,opts,"player")
    if br==nil and pr==nil then return true,nil end
    if br==nil or pr==nil then return false,"region_unproven" end
    if br~=pr then return false,"cross_region" end
    return true,nil
end

local function lockedReason(base,player,opts)
    if locked(base) or (locked(player) and not (opts and opts.allowLockedPlayer)) then return "locked" end
end

local function decisionRecord(action,reason,pi,bi,player,base,candidates,extra)
    local d={
        action=action,
        reason=reason,
        playerIndex=pi,
        baseIndex=bi,
        player=player,
        base=base,
        candidates=candidates or {},
        automatic=not (extra and extra.explicit),
    }
    if base then
        d.baseSourceIndex=base.index
        d.baseX,d.baseY=base.x,base.y
    end
    if type(player)=="table" then d.playerX,d.playerY=player.x,player.y end
    if extra then
        for k,v in pairs(extra) do if k~="explicit" then d[k]=v end end
    end
    return d
end

local function explicitFor(opts,pi,player,candidates,baseSnaps)
    local d=opts and (opts.decisionsByPlayer and opts.decisionsByPlayer[pi] or opts.decisions and opts.decisions[pi])
    if d==nil and type(opts and opts.decisions)=="table" then
        for _,v in ipairs(opts.decisions) do
            if type(v)=="table" and (v.playerIndex==pi or v.player==player) then d=v;break end
        end
    end
    if type(opts and opts.decide)=="function" then
        local ok,v=pcall(opts.decide,player,candidates,pi,baseSnaps)
        if ok and v~=nil then d=v end
    elseif type(opts and opts.resolveConflict)=="function" then
        local ok,v=pcall(opts.resolveConflict,player,candidates,pi,baseSnaps)
        if ok and v~=nil then d=v end
    end
    if type(d)=="string" then return {action=d,explicit=true} end
    if type(d)=="table" then
        local out={}
        for k,v in pairs(d) do out[k]=v end
        out.explicit=true
        return out
    end
end

local function normalizePlayer(p)
    if type(p)~="table" or (p.kind~="text" and p.kind~="texture") then return nil,"invalid_player_kind" end
    if not finite(p.x) or not finite(p.y) then return nil,"invalid_player_coord" end
    if not Conflicts.payloadKey(p) then return nil,"invalid_player_payload" end
    -- Player scan rows can omit exporter defaults. Copy the row and materialize
    -- numeric/style defaults so a same-coordinate coexistence can be sorted
    -- beside normalized base snapshots without nil comparisons.
    local out={}
    for k,v in pairs(p) do out[k]=v end
    if out.kind=="text" and (type(out.layerID)~="string" or out.layerID=="") then out.layerID="text-note" end
    if out.hasColor==nil then out.hasColor=(out.r~=nil or out.g~=nil or out.b~=nil or out.a~=nil) end
    if out.hasColor~=false then
        out.r=finite(out.r) and out.r or 0
        out.g=finite(out.g) and out.g or 0
        out.b=finite(out.b) and out.b or 0
        out.a=finite(out.a) and out.a or 1
    end
    out.scale=finite(out.scale) and out.scale or 1
    out.rotation=finite(out.rotation) and out.rotation or 0
    out.anchorX=finite(out.anchorX) and out.anchorX or 0.5
    out.anchorY=finite(out.anchorY) and out.anchorY or 0.5
    out.matchPerspective=out.matchPerspective==true
    out.applyZoom=out.applyZoom~=false
    out.minZoom=finite(out.minZoom) and out.minZoom or 0
    out.maxZoom=finite(out.maxZoom) and out.maxZoom or 24
    return out
end

local function applyAction(action,decision,candidates,baseSnaps,used,opts,player,playerIndex,allCandidates)
    local target=decision and (decision.baseSourceIndex or decision.targetIndex or decision.baseIndex)
    local chosen=nil
    if target~=nil or decision.eligibleIndex~=nil then
        for _,j in ipairs(candidates) do
            local b=baseSnaps[j]
            -- UI decisions refer to the original source-array index. Planner
            -- indexes are accepted only through the explicit eligibleIndex
            -- field so filtered base snapshots cannot collide with a source ID.
            if decision.eligibleIndex~=nil then
                if j==decision.eligibleIndex then chosen=j;break end
            elseif b and b.index==target then
                chosen=j;break
            end
        end
        if not chosen then
            for _,j in ipairs(allCandidates or {}) do
                local b=baseSnaps[j]
                if used[j] and (decision.eligibleIndex==j or (decision.eligibleIndex==nil and b.index==target)) then return nil,"base_already_claimed" end
            end
            return nil,"target_not_candidate"
        end
    elseif #candidates==1 then
        chosen=candidates[1]
    end
    if action==Conflicts.ACTION_REPLACE then
        if not chosen then return nil,"replace_target_required" end
        if used[chosen] then return nil,"base_already_claimed" end
        local base=baseSnaps[chosen]
        if locked(base) and not (opts and opts.allowLocked) then return nil,"locked" end
        if type(opts and opts.revalidate)=="function" then
            local ok,v,w=pcall(opts.revalidate,base,player,chosen,playerIndex)
            if not ok or v~=true then
                return nil,not ok and "revalidate_error" or (w or "revalidate_failed")
            end
        end
        used[chosen]=true
        return chosen
    elseif action==Conflicts.ACTION_SKIP then
        return false
    elseif action==Conflicts.ACTION_COEXIST then
        return 0
    end
    return nil,"unknown_action"
end

local function hasColor(s)
    return s.hasColor~=false and (s.r~=nil or s.g~=nil or s.b~=nil or s.a~=nil)
end

local function sameStyle(a,b)
    if hasColor(a)~=hasColor(b) then return false end
    if hasColor(a) and ((a.r or 0)~=(b.r or 0) or (a.g or 0)~=(b.g or 0)
        or (a.b or 0)~=(b.b or 0) or (a.a or 1)~=(b.a or 1)) then return false end
    return (a.scale or 1)==(b.scale or 1) and (a.rotation or 0)==(b.rotation or 0)
        and (a.anchorX or 0.5)==(b.anchorX or 0.5) and (a.anchorY or 0.5)==(b.anchorY or 0.5)
        and (a.matchPerspective==true)==(b.matchPerspective==true) and (a.applyZoom~=false)==(b.applyZoom~=false)
        and (a.minZoom or 0)==(b.minZoom or 0) and (a.maxZoom or 24)==(b.maxZoom or 24)
end

-- Keep source order across cell boundaries, including previously claimed rows.
local function spatialIndex(base,eps)
    local grid,size={},math.max(1,eps)
    for j,b in ipairs(base) do
        if type(b)=="table" and finite(b.x) and finite(b.y) then
            local x,y=math.floor(b.x/size),math.floor(b.y/size)
            grid[x]=grid[x] or {}
            local col=grid[x]
            col[y]=col[y] or {}
            local cell=col[y]
            cell[#cell+1]=j
        end
    end
    return function(p,used)
        local x,y=math.floor(p.x/size),math.floor(p.y/size)
        local all,near={},{}
        for ix=-1,1 do
            local col=grid[x+ix]
            if col then
                for iy=-1,1 do
                    local cell=col[y+iy]
                    if cell then
                        for _,j in ipairs(cell) do
                            local b=base[j]
                            local dx,dy=b.x-p.x,b.y-p.y
                            if b.kind==p.kind and (p.kind~="text" or textLayer(b)==textLayer(p))
                                and dx*dx+dy*dy<=eps*eps then all[#all+1]=j end
                        end
                    end
                end
            end
        end
        if #all>1 then table.sort(all) end
        for _,j in ipairs(all) do if not used[j] then near[#near+1]=j end end
        return near,all
    end
end

-- Plan and resolve one region's incremental merge. Automatic replacement is
-- allowed only for exact text/layer or icon identity, one unclaimed candidate,
-- matching explicit source/region evidence, and a successful optional recheck.
function Conflicts.merge(baseSnaps,playerItems,opts)
    opts=opts or {}
    local eps=finite(opts.epsilon) and opts.epsilon>=0 and opts.epsilon or 1.25
    local candidatesFor=spatialIndex(baseSnaps or {},eps)
    local decisions,used,accepted={},{},{}
    local replaced,skipped,coexist=0,0,0
    local explicitReplaced,automaticReplaced=0,0
    for pi,p0 in ipairs(playerItems or {}) do
        local p,invalid=normalizePlayer(p0)
        if not p then
            decisions[#decisions+1]=decisionRecord(Conflicts.ACTION_SKIP,invalid,pi,nil,p0,nil,{},nil)
            skipped=skipped+1
        else
            local near,allNear=candidatesFor(p,used)
            local decision=explicitFor(opts,pi,p,near,baseSnaps)
            local chosen,reason
            if decision then
                local action=decision.action or Conflicts.ACTION_COEXIST
                chosen,reason=applyAction(action,decision,near,baseSnaps,used,opts,p,pi,allNear)
                if reason then
                    decisions[#decisions+1]=decisionRecord(Conflicts.ACTION_COEXIST,reason,pi,nil,p,nil,allNear,{explicit=true,requestedAction=action})
                    coexist=coexist+1
                    accepted[#accepted+1]=p
                elseif chosen==false then
                    decisions[#decisions+1]=decisionRecord(Conflicts.ACTION_SKIP,"explicit_skip",pi,nil,p,nil,allNear,{explicit=true})
                    skipped=skipped+1
                elseif chosen==0 then
                    decisions[#decisions+1]=decisionRecord(Conflicts.ACTION_COEXIST,"explicit_coexist",pi,nil,p,nil,allNear,{explicit=true})
                    coexist=coexist+1
                    accepted[#accepted+1]=p
                else
                    decisions[#decisions+1]=decisionRecord(Conflicts.ACTION_REPLACE,"explicit_replace",pi,chosen,p,baseSnaps[chosen],allNear,{explicit=true})
                    replaced,explicitReplaced=replaced+1,explicitReplaced+1
                end
            else
                local j,replaceReason
                if #allNear>1 then reason="ambiguous_candidate"
                elseif #near==1 then
                    local b=baseSnaps[near[1]]
                    local sourceOK,sourceWhy,proven=explicitSourceRelation(b,p,opts)
                    local regionOK,regionWhy=explicitRegionRelation(b,p,opts)
                    if not sourceOK or not regionOK then reason=sourceWhy or regionWhy
                    elseif Conflicts.samePayload(b,p) and sameStyle(b,p)
                        and exportCoord(b.x)==exportCoord(p.x) and exportCoord(b.y)==exportCoord(p.y) then
                        j,replaceReason=near[1],"same_payload_unique"
                    elseif proven then j,replaceReason=near[1],"proven_source_unique"
                    elseif Conflicts.samePayload(b,p) then
                        reason=(exportCoord(b.x)~=exportCoord(p.x) or exportCoord(b.y)~=exportCoord(p.y))
                            and "position_mismatch" or "style_mismatch"
                    end
                elseif #near>1 then reason="ambiguous_candidate"
                elseif #allNear>0 then reason="base_already_claimed" end
                if j then
                    local b=baseSnaps[j]
                    local lockWhy=lockedReason(b,p,opts)
                    local recheckOK,recheckWhy=true,nil
                    if type(opts.revalidate)=="function" then
                        local ok,v,w=pcall(opts.revalidate,b,p,j,pi)
                        recheckOK=ok and v==true
                        recheckWhy=not ok and "revalidate_error" or (v~=true and (w or "revalidate_failed") or nil)
                    end
                    if not lockWhy and recheckOK then
                        used[j]=true
                        decisions[#decisions+1]=decisionRecord(Conflicts.ACTION_REPLACE,replaceReason,pi,j,p,b,allNear,{explicit=false})
                        replaced,automaticReplaced=replaced+1,automaticReplaced+1
                    else
                        reason=lockWhy or recheckWhy or "unsafe_candidate"
                        decisions[#decisions+1]=decisionRecord(Conflicts.ACTION_COEXIST,reason,pi,nil,p,nil,allNear,{explicit=false})
                        coexist=coexist+1
                        accepted[#accepted+1]=p
                    end
                else
                    reason=reason or "no_exact_payload"
                    local anchor=#near==1 and near[1] or nil
                    decisions[#decisions+1]=decisionRecord(Conflicts.ACTION_COEXIST,reason,pi,anchor,p,anchor and baseSnaps[anchor] or nil,allNear,{explicit=false})
                    coexist=coexist+1
                    accepted[#accepted+1]=p
                end
            end
        end
    end
    return {accepted=accepted,used=used,decisions=decisions,replaced=replaced,skipped=skipped,coexist=coexist,
        automaticReplaced=automaticReplaced,explicitReplaced=explicitReplaced}
end

Conflicts.plan=Conflicts.merge
Conflicts.planMerge=Conflicts.merge
Conflicts.resolve=Conflicts.merge
return Conflicts
