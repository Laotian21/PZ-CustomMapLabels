local uiText=require("CML_GlyphFallback").translate
-- Build 42: disk lots are 256 squares. Building priority uses a distinct
-- 300-square grid. Keep both; never hide marks from an unproven owner.
local ModIndex = require("CML_ModIndex")
local Registry = require("CML_Registry")
local Options = require("CML_Options")
-- A nil owner list means vanilla. This identity marks explicitly unbound
-- regions in the shared rendering, point inspector and area preview path.
local Map = { GLOBAL_SCOPE = {} }
local vanilla = "Muldraugh, KY"
-- Stock B42 spawn directories reference Muldraugh's lots. Never skip a
-- mod claiming one of these names or assume every ", KY" dir is stock.
local vanillaSpawns = {
    ["Brandenburg, KY"]=true, ["Echo Creek, KY"]=true, ["Ekron, KY"]=true,
    ["Fallas Lake, KY"]=true, ["Irvington, KY"]=true, ["March Ridge, KY"]=true,
    ["Riverside, KY"]=true, ["Rosewood, KY"]=true, ["Valley Station, KY"]=true,
    ["West Point, KY"]=true,
}
local cached, job
local exceptions, shapes = {}, {}
local localRules, revision = {}, 0
local savedRules, areaIssue, areaEpoch = {}, nil, 0
local overlay = false
local scheduled = false

local function each(list, fn)
    if list == nil then return end
    if type(list) == "table" and not list.size then
        for i = 1, #list do fn(list[i]) end
    else
        for i = 0, list:size() - 1 do fn(list:get(i)) end
    end
end

local function key(x, y) return x .. "/" .. y end
local function lookup(fn, raw, arg)
    if not fn then return nil end
    local function call(id)
        if arg then return fn(id, arg) end
        return fn(id)
    end
    local ok, value = pcall(call, raw)
    local clean = ModIndex.trimLeadingSlash(raw)
    if (not ok or not value) and clean ~= raw then ok, value = pcall(call, clean) end
    if ok then return value end
end

local function indexMod(j, raw)
    local id = ModIndex.trimLeadingSlash(raw)
    if id == "" then return end
    local folders = lookup(getMapFoldersForMod, raw)
    each(folders, function(name)
        local entry = j.byDir[name]
        if not entry or name == vanilla or entry.modId == id then return end
        if entry.modId then entry.ambiguous = true; return end
        entry.modId = id
        entry.raw = raw
    end)
end

local function loadLots(entry)
    local dir = entry.dir
    if dir:find("[/\\]") or dir:find("..", 1, true) then return end
    local files = lookup(listFilesInModDirectory, entry.raw, "media/maps/" .. dir)
    if not files then return end
    local lots, list = {}, {}
    local infoFile, spawnFile, terrain = false, false, false
    each(files, function(file)
        local name = file:lower()
        if name == "map.info" then infoFile = true
        elseif name == "spawnpoints.lua" then spawnFile = true
        elseif name:match("%.lotheader$") or name:match("%.lotpack$") or name:match("^chunkdata_") then
            terrain = true
        end
        local sx, sy = name:match("^(%d+)_(%d+)%.lotheader$")
        if sx then
            local x, y = tonumber(sx), tonumber(sy)
            if x < 10000 and y < 10000 and not lots[key(x,y)] then
                lots[key(x,y)] = true
                list[#list+1] = {x=x, y=y}
            end
        elseif name == "worldmap-annotations.lua" then
            entry.annotated = true
        end
    end)
    if #list == 0 then
        -- Require positive evidence: a failed or empty listing is not a spawn.
        entry.spawnOnly = infoFile and spawnFile and not terrain
        return
    end
    entry.lots, entry.list = lots, list
    entry.lotCount = #list
    local first=list[1]
    for _,lot in ipairs(list) do
        if lot.y<first.y or (lot.y==first.y and lot.x<first.x) then first=lot end
    end
    entry.lotAnchor={x=first.x*256+128,y=first.y*256+128}
    local ok, info = pcall(function() return getMapInfo(dir) end)
    entry.title = ok and info and type(info.title) == "string" and info.title ~= "" and info.title or dir
    local mod = lookup(getModInfoByID, entry.raw)
    local good, wid = pcall(function()
        if mod and type(mod.getWorkshopID) == "function" then return mod:getWorkshopID() end
    end)
    if good and type(wid) == "string" and wid:match("^[0-9]+$") then entry.workshopId = wid end
end

-- Incrementally load directories, not just the list of enabled mods. No
-- partial index is exposed to renderers or export dialogs.
local function indexDirectory(j, entry)
    if entry.dir == vanilla then j.vanilla = entry; return end
    if not entry.modId and j.byDir[vanilla] and vanillaSpawns[entry.dir] then return end
    local loaded = entry.modId and not entry.ambiguous and pcall(loadLots,entry)
    if loaded and entry.spawnOnly then return end
    if not loaded or not entry.lots then
        j.unresolved = true
        entry.issue = entry.ambiguous and "Ambiguous" or (entry.modId and "MissingLots" or "UnknownDir")
        print("[CML] Unknown coverage for " .. entry.dir .. "; retaining lower marks")
        return
    end
    j.authorMaps[entry.modId]=true
    for _, lot in ipairs(entry.list) do
        -- Invert floor(cell300 * 300 / 256) and check its diagonal
        -- neighbour, mirroring the two tests in MapFiles.postLoad.
        local x = math.ceil(lot.x * 256 / 300)
        local y = math.ceil(lot.y * 256 / 300)
        if math.floor(x * 300 / 256) == lot.x and math.floor(y * 300 / 256) == lot.y
            and entry.lots[key(lot.x+1,lot.y+1)] then
            local k = key(x,y)
            local cell = j.grid[k]
            if not cell then
                cell = {x=x, y=y, maps={}}
                j.grid[k] = cell
                j.cells[#j.cells+1] = cell
            end
            cell.maps[#cell.maps+1] = entry
        end
    end
    entry.list = nil
end

local function start()
    local j = { maps={}, byDir={}, cells={}, grid={}, ids={}, authorMaps={}, pos=1, dirPos=1 }
    if not getLotDirectories or not getMapFoldersForMod or not listFilesInModDirectory then return j end
    each(getLotDirectories(), function(dir)
        if type(dir) == "string" and dir ~= "" and not j.byDir[dir] then
            local entry = { dir=dir, rank=#j.maps+1 }
            j.maps[entry.rank] = entry
            j.byDir[dir] = entry
        end
    end)
    if #j.maps > 1 or (#j.maps == 1 and not j.byDir[vanilla]) then
        each(getActivatedMods(), function(id) j.ids[#j.ids+1] = id end)
    end
    return j
end

local function advance(limit)
    if not job then job = start() end
    local stop = math.min(#job.ids, job.pos+limit-1)
    while job.pos <= stop do
        indexMod(job, job.ids[job.pos])
        job.pos = job.pos + 1
    end
    if job.pos <= #job.ids then return false end
    local last = math.min(#job.maps, job.dirPos+math.max(1,math.floor(limit/6))-1)
    while job.dirPos <= last do
        indexDirectory(job, job.maps[job.dirPos])
        job.dirPos = job.dirPos+1
    end
    if job.dirPos <= #job.maps then return false end
    job.ids, job.byDir = nil,nil
    cached, job = job, nil
    return true
end

local function tick()
    if not scheduled then return end
    local ok, done = pcall(advance, 12)
    if not ok or done then
        if not ok then
            print("[CML] Map index unavailable: " .. tostring(done))
            cached, job = { grid={}, cells={}, maps={}, unresolved=true }, nil
        end
        scheduled = false
        Events.OnTickEvenPaused.Remove(tick)
        if CustomMapLabels.markDirty then CustomMapLabels.markDirty(false) end
    end
end

function Map.invalidate(reset)
    if scheduled and Events and Events.OnTickEvenPaused and Events.OnTickEvenPaused.Remove then
        Events.OnTickEvenPaused.Remove(tick)
    end
    scheduled = false
    job, cached = nil, nil
    revision = revision + 1
    if reset then
        exceptions, overlay, localRules = {}, false, {}
        savedRules, areaIssue, areaEpoch = {}, nil, areaEpoch+1
    end
end

function Map.ensure()
    if not cached and not job then
        if Events and Events.OnTickEvenPaused and Events.OnTickEvenPaused.Add and Events.OnTickEvenPaused.Remove then
            local ok, result = pcall(start)
            if ok then
                job = result
                if #job.ids == 0 then
                    advance(100000)
                else
                    scheduled = true
                    Events.OnTickEvenPaused.Add(tick)
                end
            else
                job, cached = nil, { grid={}, cells={}, maps={}, unresolved=true }
            end
        elseif not pcall(advance, 100000) then
            job, cached = nil, { grid={}, cells={}, maps={}, unresolved=true }
        end
    end
    return cached
end

-- A translation or a spawn point may ship media/maps too. Only use
-- verified terrain from the existing coverage index for uncatalogued maps.
-- Unloaded or ambiguous folders remain available in the all-mods view.
function Map.hasMapData(raw)
    local id=ModIndex.trimLeadingSlash(raw)
    return cached and cached.authorMaps and cached.authorMaps[id]==true or false
end

-- Optional per-directory include and exclude areas. Rectangles and ordered
-- polygon vertices use world coordinates, not lotheader indices.
local function inside(area,x,y)
    if not area.points then
        return x >= area.x1 and x <= area.x2 and y >= area.y1 and y <= area.y2
    end
    local hit, p = false, area.points[#area.points]
    for _, q in ipairs(area.points) do
        if (p.y>y) ~= (q.y>y) and x < (q.x-p.x)*(y-p.y)/(q.y-p.y)+p.x then hit = not hit end
        p = q
    end
    return hit
end

local function allowed(entry,x,y)
    local rule = shapes[entry.dir]
    if not rule then return true end
    local hit = #rule.include == 0
    for _, area in ipairs(rule.include) do if inside(area,x,y) then hit = true end end
    for _, area in ipairs(rule.exclude) do if inside(area,x,y) then return false end end
    return hit
end

function Map.setAreas(dir, rule)
    if type(dir) ~= "string" then return false end
    local copy = { include={}, exclude={} }
    if rule then
        if type(rule) ~= "table" then return false end
        for k, dest in pairs(copy) do
            if rule[k] and type(rule[k]) ~= "table" then return false end
            for _, area in ipairs(rule[k] or {}) do
                if type(area) ~= "table" then return false end
                if area.points then
                    if type(area.points) ~= "table" or #area.points < 3 then return false end
                    local points = {}
                    for i,v in ipairs(area.points) do
                        if type(v) ~= "table" or type(v.x) ~= "number" or type(v.y) ~= "number" then return false end
                        points[i] = { x=v.x, y=v.y }
                    end
                    dest[#dest+1] = { points=points }
                else
                    for _, f in ipairs({"x1","x2","y1","y2"}) do if type(area[f]) ~= "number" then return false end end
                    if area.x1 > area.x2 or area.y1 > area.y2 then return false end
                    dest[#dest+1] = { x1=area.x1,y1=area.y1,x2=area.x2,y2=area.y2 }
                end
            end
        end
    end
    shapes[dir] = rule and copy or nil
    revision = revision + 1
    if CustomMapLabels.markDirty then CustomMapLabels.markDirty(false) end
    return true
end

local function covers(entry,x,y)
    return entry.lots and entry.lots[key(math.floor(x/256),math.floor(y/256))] and allowed(entry,x,y)
end

function Map.at(x,y)
    local j = Map.ensure()
    if not j or j.unresolved or not x or not y then return nil end
    local cell = j.grid[key(math.floor(x/300), math.floor(y/300))]
    if cell then
        for _, entry in ipairs(cell.maps) do
            if j.vanilla and j.vanilla.rank < entry.rank then break end
            if covers(entry,x,y) then return entry, cell end
        end
    end
    return nil, cell
end

local function matches(ids,id)
    for _, alias in ipairs(ids or {}) do
        if ModIndex.trimLeadingSlash(alias) == id then return true end
    end
    return false
end

-- Single decision path for rendering and the on-demand inspector. The
-- inspector describes the coverage filter only, not icon or zoom visibility.
local function decide(owner, cell, x, y, modIds)
    if not cached then return false, "Pending" end
    if cached.unresolved or #cached.maps == 0 then return false, "Unknown" end
    if not owner then return false, "NoOwner" end
    if exceptions[owner.dir] then return false, "Exception" end
    if not modIds then
        if cached.vanilla and owner.rank < cached.vanilla.rank then return true, "Below" end
        return false, "NoBase"
    end
    if matches(modIds,owner.modId) then return false, "SameMap" end
    for _, lower in ipairs(cell.maps) do
        if lower.rank > owner.rank and matches(modIds,lower.modId) and covers(lower,x,y) then
            return true, "Below"
        end
    end
    return false, "Unconfirmed"
end

-- An explicit area may cover a gap at a lot edge, but never a different
-- effective map, an unknown directory, or land outside the priority grid.
local function targetAt(owner,cell,x,y)
    if owner then return owner end
    if cell and cached and not cached.unresolved then
        for _, entry in ipairs(cell.maps) do
            if cached.vanilla and entry.rank > cached.vanilla.rank then break end
            if allowed(entry,x,y) then return entry end
        end
    end
end

-- The optional expansion supplies verified snapshots. Temporary edits
-- shadow (but never mutate) saved rules, including a temporary reset.
function Map.areaEpoch()
    return areaEpoch
end

function Map.replaceSavedAreas(rules,issue)
    savedRules,areaIssue=rules,issue
    revision=revision+1
end

local function activeRule(dir)
    if localRules[dir]~=nil then return localRules[dir] end
    return savedRules[dir]
end

function Map.areaTarget(x,y)
    local owner,cell = Map.at(x,y)
    local entry = targetAt(owner,cell,x,y)
    if not entry then return nil end
    local saved=savedRules[entry.dir]
    return {x=x,y=y,dir=entry.dir,id=entry.modId,ambiguous=entry.ambiguous,revision=revision,
        saved=saved~=nil and saved.id==entry.modId, temporary=localRules[entry.dir]~=nil,
        blocked=exceptions[entry.dir] or Options.get("hideCovered") ~= true}
end

function Map.isAreaCurrent(target)
    if not target or target.revision ~= revision then return false end
    local current = Map.areaTarget(target.x,target.y)
    return current and not current.blocked and current.dir == target.dir and current.id == target.id
end

function Map.copyAreas(target)
    local rule = activeRule(target.dir)
    if rule and rule.id == target.id then return rule.copy(),rule.priority or "keep" end
    return {},"keep"
end

-- Preview the winning brush only in the edited map's effective grid.
-- Eligibility of a specific label still goes through Map.decision.
function Map.areaSample(rule,x,y)
    local action=rule.sample(x,y)
    if not action then return nil end
    local owner,cell=Map.at(x,y)
    local target=targetAt(owner,cell,x,y)
    if target and target.dir==rule.dir and target.modId==rule.id and not exceptions[target.dir] then
        return action
    end
end

-- Predicates are built by the optional editor from validated, private shapes.
function Map.applyAreas(target,rule,persisted)
    if not Map.isAreaCurrent(target) then return false end
    if rule and (rule.dir~=target.dir or rule.id~=target.id or type(rule.sample)~="function"
        or type(rule.copy)~="function") then return false end
    if persisted then
        savedRules[target.dir]=rule
        localRules[target.dir]=nil
        areaIssue=nil
    else
        localRules[target.dir]=rule or false
    end
    revision = revision + 1
    if CustomMapLabels.markDirty then CustomMapLabels.markDirty(false) end
    return true
end

local function managedDecision(owner,cell,x,y,modIds,preview)
    local target = targetAt(owner,cell,x,y)
    if target and not exceptions[target.dir] then
        local rule = activeRule(target.dir)
        if preview and preview.dir == target.dir then rule = preview end
        if rule and rule.id == target.modId then
            local action = rule.sample(x,y)
            if action then
                local lower = decide(target,cell,x,y,modIds)
                if lower then
                    if action=="keep" then return false,"AreaKeep",target.dir end
                    if action=="hide" then return true,"AreaHide",target.dir end
                end
            end
        end
    end
    local hidden, reason = decide(owner,cell,x,y,modIds)
    return hidden, reason, owner and owner.dir
end

function Map.decision(x,y,modIds,preview)
    if modIds==Map.GLOBAL_SCOPE then return false,"Global" end
    if Options.get("hideCovered") ~= true then return false, "Disabled" end
    local owner,cell=Map.at(x,y)
    return managedDecision(owner,cell,x,y,modIds,preview)
end

function Map.hidden(x,y,modIds)
    local hidden = Map.decision(x,y,modIds)
    return hidden
end

-- Manual filters never change native town suppression or map ownership.
function Map.nativeHidden(x,y,modIds)
    if Options.get("hideCovered") ~= true then return false end
    local owner, cell = Map.at(x,y)
    local hidden = decide(owner,cell,x,y,modIds)
    return hidden
end

-- Return plain snapshots, never mutable index entries. The stock directory
-- is an ordering reference, not proof of stock terrain at this location.
function Map.describePoint(x,y)
    local owner, cell = Map.at(x,y)
    local hidden, reason, filterDir = managedDecision(owner,cell,x,y,nil)
    local info = {x=x, y=y, cx=math.floor(x/300), cy=math.floor(y/300),
        lx=math.floor(x/256), ly=math.floor(y/256), maps={},
        owner=owner and owner.dir, filterDir=filterDir, vanillaHidden=hidden, reason=reason}
    if not cached then return info end
    info.areaIssue=areaIssue
    info.paused={}
    local live={}
    for _,entry in ipairs(cached.maps) do
        if entry.lots and not cached.unresolved and not entry.ambiguous then live[entry.dir]=entry end
    end
    for dir,rule in pairs(savedRules) do
        local entry=live[dir]
        if not entry or entry.modId~=rule.id or (cached.vanilla and cached.vanilla.rank<entry.rank) then
            info.paused[#info.paused+1]=dir
        end
    end
    table.sort(info.paused)
    local target=targetAt(owner,cell,x,y)
    if target then
        local rule=activeRule(target.dir)
        if rule and rule.id==target.modId then
            info.areaPriority=rule.priority or "keep"
            info.areaSource=localRules[target.dir] and "AreaTemporary" or "AreaSaved"
        elseif rule==false and savedRules[target.dir] then
            info.areaSource="AreaReset"
        end
        info.areaDir=target.dir
    end
    cell = cached.grid[key(info.cx,info.cy)]
    local priority = {}
    if cell then
        for _, entry in ipairs(cell.maps) do priority[entry] = true end
    end
    local lot = key(info.lx,info.ly)
    for _, entry in ipairs(cached.maps) do
        local status = entry.issue
        local onLot = entry.lots and entry.lots[lot]
        if entry == cached.vanilla then
            status = "Base"
        elseif priority[entry] or onLot then
            if not priority[entry] then status = "NoGrid"
            elseif not onLot then status = "NoLot"
            elseif not allowed(entry,x,y) then status = "Outside"
            elseif cached.unresolved then status = "Unknown"
            elseif owner == entry then status = "Winner"
            elseif cached.vanilla and cached.vanilla.rank < entry.rank then status = "AfterBase"
            else status = "Lower" end
        end
        if status then
            info.maps[#info.maps+1] = {dir=entry.dir, id=entry.modId, rank=entry.rank,
                workshopId=entry.workshopId, status=status}
        end
    end
    return info
end

-- Known map boundaries take precedence over the historical radius heuristic.
function Map.hasFootprint(ids)
    local j = Map.ensure()
    if j and not j.unresolved then
        for _, entry in ipairs(j.maps) do
            if entry.lots and matches(ids,entry.modId) then return true end
        end
    end
    return false
end

function Map.catalog(entry)
    if not entry then return nil end
    for _, m in ipairs(Registry.mods) do if matches(m.modIds,entry.modId) then return m end end
end

-- Both automatic naming and the workbench must use a cell actually owned
-- by this directory. Cache geometry only, never live symbols or settings.
local function buildCenters(j)
    if j.centers and j.centerRevision==revision then return j.centers end
    local centers={}
    for _,cell in ipairs(j.cells) do
        local x,y=cell.x*300+150,cell.y*300+150
        local owner=Map.at(x,y)
        if owner then
            local p=centers[owner] or {sx=0,sy=0,n=0}
            p.sx,p.sy,p.n=p.sx+x,p.sy+y,p.n+1
            centers[owner]=p
        end
    end
    for _,cell in ipairs(j.cells) do
        local x,y=cell.x*300+150,cell.y*300+150
        local owner=Map.at(x,y)
        local p=owner and centers[owner]
        if p then
            local d=(x-p.sx/p.n)^2+(y-p.sy/p.n)^2
            if not p.dist or d<p.dist then p.dist,p.x,p.y=d,x,y end
        end
    end
    j.centers,j.centerRevision=centers,revision
    return centers
end

function Map.revision() return revision end

function Map.nameCenter(entry)
    local j=Map.ensure()
    if not j or j.unresolved then return end
    local p=buildCenters(j)[entry]
    if p then return p.x,p.y,math.min(3.5,2+math.sqrt(p.n)/3) end
end

-- A completed engine scan supersedes the filename heuristic. Standalone
-- callers without a live inventory retain the conservative fallback.
function Map.discover(add,occupied)
    local j=Map.ensure()
    if not j or j.unresolved then return end
    for _,entry in ipairs(j.maps) do
        local hasTown=(occupied and occupied[entry]) or (not occupied and entry.annotated)
        if entry.lots and not hasTown and not Map.catalog(entry) then
            local x,y,scale=Map.nameCenter(entry)
            if x then
                add({key="CML_Auto_"..entry.dir,modIds={entry.modId},autoText=entry.title,
                    autoDir=entry.dir,type="Town",x=x,y=y,scale=scale})
            end
        end
    end
end

function Map.isGridVisible() return overlay end
function Map.setGridVisible(value)
    if value then Map.ensure() end
    overlay=value==true
    return true
end

function Map.addMenu(menu, mapUI, x,y)
    local j = Map.ensure()
    if not j or #j.maps < 2 then return end
    local owner = Map.at(x,y)
    local label = uiText("UI_CML_MapGrid")
    if owner then
        label = label .. " - " .. owner.dir .. " (" .. owner.modId .. ")"
        if owner.workshopId then label = label .. " / " .. owner.workshopId end
    end
    if j.unresolved then label = label .. " - " .. uiText("UI_CML_MapUncertain") end
    menu:addOption(label, mapUI, function() Map.setGridVisible(not overlay) end)
    if owner then
        local name = exceptions[owner.dir] and "UI_CML_MapRestore" or "UI_CML_MapExcept"
        menu:addOption(uiText(name) .. " - " .. owner.dir, mapUI, function()
            exceptions[owner.dir] = not exceptions[owner.dir]
            revision = revision + 1
            CustomMapLabels.markDirty(true)
        end)
    end
end

-- Lazily group edge-connected cells with identical map stacks. Keep the
-- original per-cell borders and ownership, only merge the captions.
local function regionFor(grid, first)
    if first.region then return first.region end
    local queue = {first}
    first.region = first
    local function visit(x,y)
        local cell = grid[key(x,y)]
        if not cell or cell.region or #cell.maps ~= #first.maps then return end
        for i, entry in ipairs(first.maps) do
            if cell.maps[i] ~= entry then return end
        end
        cell.region = first
        queue[#queue+1] = cell
    end
    local i = 1
    while i <= #queue do
        local cell = queue[i]
        visit(cell.x-1,cell.y)
        visit(cell.x+1,cell.y)
        visit(cell.x,cell.y-1)
        visit(cell.x,cell.y+1)
        i = i+1
    end
    return first
end

-- Read only the existing priority grid. Share the overlay's connected
-- components, but choose a stable representative regardless of pan order.
function Map.visitStacks(visit)
    local j=Map.ensure()
    if not j or j.unresolved then return end
    local regions,order={},{}
    for _,cell in ipairs(j.cells) do
        local root=regionFor(j.grid,cell)
        local part=regions[root]
        if not part then
            part={first=cell,count=0,x1=cell.x,y1=cell.y,x2=cell.x,y2=cell.y}
            regions[root]=part
            order[#order+1]=part
        end
        local first=part.first
        if cell.y<first.y or (cell.y==first.y and cell.x<first.x) then part.first=cell end
        part.count=part.count+1
        part.x1,part.x2=math.min(part.x1,cell.x),math.max(part.x2,cell.x)
        part.y2=math.max(part.y2,cell.y)
    end
    table.sort(order,function(a,b)
        if a.first.y~=b.first.y then return a.first.y<b.first.y end
        return a.first.x<b.first.x
    end)
    for _,part in ipairs(order) do visit(part) end
end

-- A lower map can legitimately be covered by another map. Check the
-- declared terrain itself, independently of order, filters or exceptions.
function Map.scopeContains(entries,x,y)
    local lot=key(math.floor(x/256),math.floor(y/256))
    for _,entry in ipairs(entries) do
        if entry.lots[lot] then return true end
    end
    return false
end

local function mapCaption(entry, region)
    local catalog = Map.catalog(entry)
    local best, distance
    if catalog then
        for _, label in ipairs(catalog.labels) do
            if label.type == "Town" and label.x and label.y then
                local dx = label.x - (region.x*300+150)
                local dy = label.y - (region.y*300+150)
                local d = dx*dx + dy*dy
                if not distance or d < distance then best, distance = label, d end
            end
        end
        if not best and #catalog.labels == 1 then best = catalog.labels[1] end
    end
    if best and best.key then
        local engine = CustomMapLabels.Engine
        local name = engine and engine.getDraftDisplayText(best.key)
        if not name and getTextOrNull then name = getTextOrNull(best.key) end
        if name and name ~= best.key then
            name = Registry.singleLine(name)
            if name ~= "" then return name end
        end
    end
    return Registry.singleLine(entry.title or entry.dir)
end

local function drawCaptions(ui, groups, width, height)
    if #groups == 0 then return end
    local font = UIFont and UIFont.Small
    local tm = getTextManager and getTextManager()
    local h = (tm and font and tm:getFontHeight(font) or 18) + 6
    local drawn = {}
    for _, group in ipairs(groups) do
        local names = {}
        for i, entry in ipairs(group.region.maps) do names[i] = mapCaption(entry, group.region) end
        local text = table.concat(names, " > ")
        local w = (tm and font and tm:MeasureStringX(font,text) or #text*9) + 12
        local x = math.floor(math.max(2, math.min(width-w-2, (group.left+group.right-w)/2)))
        local y = math.floor(math.max(2, group.top+5))
        local visible = w+4 <= width and y+h <= math.min(height,group.bottom)
        for _, box in ipairs(drawn) do
            if x < box.x+box.w+4 and x+w+4 > box.x and math.abs(y-box.y) < h+3 then
                visible = false
                break
            end
        end
        if visible then
            drawn[#drawn+1] = {x=x,y=y,w=w}
            if ui.drawRect then ui:drawRect(x,y,w,h,0.66,0.06,0.10,0.11) end
            ui:drawTextCentre(text,x+w/2,y+3,group.r,group.g,group.b,1,font)
        end
    end
end

local function render(ui)
    local api = ui.javaObject:getAPIv3()
    local width, height = ui:getWidth(), ui:getHeight()
    local minX, minY, maxX, maxY = -1e9,-1e9,1e9,1e9
    if api.uiToWorldX and api.uiToWorldY then
        local x1, x2 = api:uiToWorldX(0,0), api:uiToWorldX(width,0)
        local x3, x4 = api:uiToWorldX(width,height), api:uiToWorldX(0,height)
        local y1, y2 = api:uiToWorldY(0,0), api:uiToWorldY(width,0)
        local y3, y4 = api:uiToWorldY(width,height), api:uiToWorldY(0,height)
        minX, maxX = math.min(x1,x2,x3,x4)-300,math.max(x1,x2,x3,x4)
        minY, maxY = math.min(y1,y2,y3,y4)-300,math.max(y1,y2,y3,y4)
    end
    local groups, byRegion = {}, {}
    for _, cell in ipairs(cached.cells) do
        local x,y = cell.x*300,cell.y*300
        if x >= minX and y >= minY and x <= maxX and y <= maxY then
            local x1,y1 = api:worldToUIX(x,y),api:worldToUIY(x,y)
            local x2,y2 = api:worldToUIX(x+300,y),api:worldToUIY(x+300,y)
            local x3,y3 = api:worldToUIX(x+300,y+300),api:worldToUIY(x+300,y+300)
            local x4,y4 = api:worldToUIX(x,y+300),api:worldToUIY(x,y+300)
            if math.max(x1,x2,x3,x4)>=0 and math.min(x1,x2,x3,x4)<width
                and math.max(y1,y2,y3,y4)>=0 and math.min(y1,y2,y3,y4)<height then
                local owner = Map.at(x+150,y+150)
                local r,g,b = 0.2,0.95,0.76
                if #cell.maps > 1 then r,g,b=1,0.48,0.14 end
                if not owner or exceptions[owner.dir] then r,g,b=0.8,0.8,0.8 end
                ui:drawLine(nil,x1,y1,x2,y2,2,0.85,r,g,b)
                ui:drawLine(nil,x2,y2,x3,y3,2,0.85,r,g,b)
                ui:drawLine(nil,x3,y3,x4,y4,2,0.85,r,g,b)
                ui:drawLine(nil,x4,y4,x1,y1,2,0.85,r,g,b)
                if math.abs(x3-x1)+math.abs(x4-x2)>150 then
                    local region = regionFor(cached.grid,cell)
                    local group = byRegion[region]
                    if not group then
                        group = {region=region,left=width,right=0,top=height,bottom=0,r=r,g=g,b=b}
                        byRegion[region] = group
                        groups[#groups+1] = group
                    end
                    group.left = math.min(group.left,x1,x2,x3,x4)
                    group.right = math.max(group.right,x1,x2,x3,x4)
                    group.top = math.min(group.top,y1,y2,y3,y4)
                    group.bottom = math.max(group.bottom,y1,y2,y3,y4)
                end
            end
        end
    end
    drawCaptions(ui,groups,width,height)
end

function Map.render(ui)
    if overlay and cached then
        local ok, err = pcall(render,ui)
        if not ok then overlay = false; print("[CML] Map overlay: " .. tostring(err)) end
    end
end

CustomMapLabels.MapIndex = Map
return Map
