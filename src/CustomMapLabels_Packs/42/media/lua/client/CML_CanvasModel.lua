-- The persisted model contains only editable world data, never UI references.
local Json=require("CML_Json")
local Shapes=require("CML_CanvasShapes")
local Scale=require("CML_CanvasScale")
local Model={FORMAT="CML_CANVAS_V1",FORMAT_V2="CML_CANVAS_V2",FORMAT_V3="CML_CANVAS_V3",FORMAT_V4="CML_CANVAS_V4",FORMAT_V5="CML_CANVAS_V5",MAX_LINE_STYLES=256,MAX_LINE_INDEX=4096,MAX_ITEMS=5000,MAX_POINTS=20000,MAX_CHARS=1048576,MAX_REVISION=9007199254740990}
local function range(v,a,b) return type(v)=="number" and v>=a and v<=b end
local function integer(v) return range(v,0,Model.MAX_REVISION) and v==math.floor(v) end
local function coord(v) return range(v,-10000000,10000000) end
local function idOk(v) return type(v)=="string" and #v>0 and #v<=96 and v:match("^[A-Za-z0-9_.:%-]+$")~=nil end
local function clone(v,seen)
    if type(v)~="table" or v==Json.null then return v end
    seen=seen or {};if seen[v] then return seen[v] end
    local out={};seen[v]=out
    if Json.getContainerType(v)=="array" then Json.array(out) end
    for k,x in pairs(v) do out[k]=clone(x,seen) end
    return out
end
function Model.clone(v) return clone(v) end
local function keys(s)
    local set={};for k in s:gmatch("%S+") do set[k]=true end;return set
end
local function object(v,set)
    if type(v)~="table" or v==Json.null or Json.getContainerType(v)=="array" then return false end
    for k in pairs(v) do if not set[k] then return false end end
    return true
end
local function list(v,limit,allowEmptyObject)
    if type(v)~="table" or v==Json.null or #v>limit then return false end
    if Json.getContainerType(v)=="object" and not (allowEmptyObject and #v==0) then return false end
    local n=0
    for k in pairs(v) do if not integer(k) or k==0 or k>#v then return false end;n=n+1 end
    return n==#v
end
local channels=keys("r g b a")
local function color(v)
    if type(v)=="string" then return v:match("^#%x%x%x%x%x%x$")~=nil end
    if not object(v,channels) or v.r==nil or v.g==nil or v.b==nil then return false end
    for _,n in pairs(v) do if not range(n,0,1) then return false end end
    return true
end
local limits={width={.1,128},alpha={0,1},scale={.05,16},fontSize={4,256},minZoom={0,24},maxZoom={0,24},
    referenceScale={Scale.MIN,Scale.MAX},
    rotation={-360,360},padding={0,64},wrapWidth={1,4096},lineHeight={1,512},smoothing={0,1},fillAlpha={0,1},dashPhase={-4096,4096},
    letterSpacing={-10,64},lineSpacing={-32,128},paragraphSpacing={0,128},opacity={0,1}}
local colors=keys("ink halo background backgroundBorder fill color")
-- Wire format is a property of the selected content, not the editor or the
-- local font installation. An old selection in a new board stays portable.
function Model.formatFor(version)
    if version==1 then return Model.FORMAT end
    if version==2 then return Model.FORMAT_V2 end
    if version==3 then return Model.FORMAT_V3 end
    if version==4 then return Model.FORMAT_V4 end
    if version==5 then return Model.FORMAT_V5 end
end
function Model.itemVersion(item)
    local s=item and item.style
    if s and (s.letterSpacing~=nil or s.lineSpacing~=nil or s.paragraphSpacing~=nil
        or s.opacity~=nil or s.tintMode~=nil
        or (item.kind=="icon" and (s.stroke~=nil or s.halo~=nil or s.shadow~=nil or s.glow~=nil
            or s.background~=nil or s.backgroundBorder~=nil or s.padding~=nil
            or s.flipX~=nil or s.flipY~=nil))) then return 5 end
    if item.kind=="icon" or (s and (s.anchorX~=nil or s.anchorY~=nil or s.matchPerspective~=nil
        or s.bold~=nil or s.underline~=nil or s.strike~=nil or s.italic~=nil)) then return 4 end
    if s and (s.lineStyles or s.shadow or s.glow) then return 3 end
    if item.leaderRoute or (s and (s.layout or s.titleSize or s.titleInk or s.columnGap
        or s.bracket or s.fontId or s.fontVersion)) then return 2 end
    return 1
end
function Model.requiredVersion(doc)
    local version=1
    for _,v in ipairs(doc.items or {}) do
        version=math.max(version,Model.itemVersion(v))
        if version>=5 then break end
    end
    return version
end
function Model.wireVersion(doc)
    -- New writes always use V5. Legacy documents are accepted by decode and
    -- upgraded by serialization without requiring a separate user action.
    return 5
end
local rowKeys=keys("line ink fontSize fontId fontVersion bold")
local effectKeys=keys("color strength")
local function fontPair(s)
    return type(s.fontId)=="string" and #s.fontId<=40 and s.fontId:match("^[a-z][a-z0-9_%-]*$")
        and integer(s.fontVersion) and range(s.fontVersion,1,65535)
end
local function rowFont(row)
    if row.fontId==nil or row.fontId=="native" then return row.fontVersion==nil end
    return fontPair(row)
end
-- Presets can be applied to shorter text. Keep inactive row references so
-- that adding the missing manual lines reactivates their original styles.
local function lineStyles(rows)
    if not list(rows,Model.MAX_LINE_STYLES) or #rows==0 then return false end
    local last=0
    for _,row in ipairs(rows) do
        if not object(row,rowKeys) or not integer(row.line) or row.line<=last or row.line>Model.MAX_LINE_INDEX
            or (row.ink==nil and row.fontSize==nil and row.bold==nil and row.fontId==nil)
            or (row.ink~=nil and not color(row.ink)) or (row.fontSize~=nil and not range(row.fontSize,4,256))
            or (row.bold~=nil and type(row.bold)~="boolean")
            or not rowFont(row) then return false end
        last=row.line
    end
    return true
end
local function validStyle(s,isText,isIcon)
    if s==nil then return true end
    if type(s)~="table" or s==Json.null or Json.getContainerType(s)=="array" then return false end
    for k,v in pairs(s) do
        local lim=limits[k]
        if lim then if not range(v,lim[1],lim[2]) then return false end
        elseif channels[k] then if not range(v,0,1) then return false end
        elseif colors[k] then if not color(v) then return false end
        elseif (isText or isIcon) and (k=="anchorX" or k=="anchorY") then
            if not range(v,0,1) then return false end
        elseif (isText or isIcon) and k=="matchPerspective" then
            if type(v)~="boolean" then return false end
        elseif isIcon and (k=="flipX" or k=="flipY") then
            if type(v)~="boolean" then return false end
        elseif isText and (k=="bold" or k=="underline" or k=="strike" or k=="italic") then
            if type(v)~="boolean" then return false end
        elseif isText and k=="lineStyles" then
            if not lineStyles(v) then return false end
        elseif (isText or isIcon) and (k=="shadow" or k=="glow") then
            if not object(v,effectKeys) or not color(v.color) or not range(v.strength,0,1) then return false end
        elseif isText and k=="layout" then
            if v~="list" and v~="vertical" and v~="columns" then return false end
        elseif isText and k=="titleSize" then
            if s.layout~="list" or not range(v,4,256) then return false end
        elseif isText and k=="titleInk" then
            if s.layout~="list" or not color(v) then return false end
        elseif isText and k=="columnGap" then
            if (s.layout~="columns" and s.layout~="vertical") or not range(v,0,128) then return false end
        elseif isText and k=="bracket" then
            if v~="left" and v~="right" and v~="both" then return false end
        elseif isText and (k=="fontId" or k=="fontVersion") then
            -- The local marker cannot collide with a portable font identifier.
            if not fontPair(s) and not (s.fontId=="@follow" and s.fontVersion==1) then return false end
        elseif k=="stroke" then
            if isText or isIcon then if not range(v,0,12) then return false end
            elseif not color(v) then return false end
        elseif (isText or isIcon) and k=="tintMode" then
            if v~="auto" and v~="none" and v~="tint" then return false end
        elseif (isText or isIcon) and k=="background" then
            if not color(v) then return false end
        elseif (isText or isIcon) and k=="backgroundBorder" then
            if not color(v) then return false end
        elseif (isText or isIcon) and k=="padding" then
            if not range(v,0,64) then return false end
        elseif k=="dash" then
            if v~="solid" and v~="dashed" and v~="dotted" and not (list(v,2) and range(v[1],.5,1024) and range(v[2],.5,1024)) then return false end
        elseif k=="arrow" then if v~="both" and v~="start" and v~="end" then return false end
        elseif k=="visible" or ((isText or isIcon) and k=="fixedSize") then if type(v)~="boolean" then return false end
        elseif k=="align" then if v~="left" and v~="center" and v~="right" then return false end
        elseif k=="lineColors" then
            if not list(v,256,true) then return false end
            for _,c in ipairs(v) do if not color(c) then return false end end
        else return false end
    end
    return (s.minZoom or 0)<=(s.maxZoom or 24)
end
local fields={}
for kind,extra in pairs({icon="x y symbolId",text="x y text",note="x y text leader leaderRoute numbered",circle="cx cy r",ellipse="cx cy rx ry",rect="x1 y1 x2 y2",
    polyline="points",polygon="points",freehand="points",line="points",arrow="points"}) do
    fields[kind]=keys("id kind layerId style revision generation groupId locked "..extra)
end
local pointKeys=keys("x y")
function Model.pointCount(v)
    return v.points and #v.points or (v.leaderRoute and 3 or (v.leader and 2 or 1))
end
function Model.validNumber(text)
    return type(text)=="string" and #text<=6 and text:match("^[1-9]%d*$")~=nil
end
function Model.validateItem(v)
    if type(v)~="table" or not fields[v.kind] or not object(v,fields[v.kind]) or not idOk(v.id)
        or (v.layerId~=nil and not idOk(v.layerId)) or (v.groupId~=nil and not idOk(v.groupId))
        or (v.locked~=nil and type(v.locked)~="boolean")
        or (v.revision~=nil and not integer(v.revision)) then return false,"invalid canvas item" end
    if v.generation~=nil and (not integer(v.generation) or v.generation<1 or not v.revision
        or v.generation>v.revision) then return false,"invalid canvas generation" end
    local text=v.kind=="note" or v.kind=="text"
    if not validStyle(v.style,text,v.kind=="icon") then return false,"invalid style" end
    if v.kind=="icon" then
        -- Only registered symbol identifiers travel. A receiver resolves them
        -- through the game registry, never as an arbitrary texture path.
        if not coord(v.x) or not coord(v.y) or type(v.symbolId)~="string" or #v.symbolId>128
            or not v.symbolId:find("%S") or v.symbolId:find("%c") then return false,"invalid symbol reference" end
    elseif text then
        if not coord(v.x) or not coord(v.y) or type(v.text)~="string" or #v.text>4096 or not v.text:find("%S") then return false,"invalid text" end
        if v.numbered~=nil and (v.numbered~=true or v.leader~=nil or not Model.validNumber(v.text)
            or (v.style and (v.style.layout or v.style.bracket))) then
            return false,"invalid note number"
        end
        if v.leader~=nil and (not object(v.leader,pointKeys) or not coord(v.leader.x) or not coord(v.leader.y)) then
            return false,"invalid note leader"
        end
        if v.leaderRoute~=nil and (not v.leader or (v.leaderRoute~="hv" and v.leaderRoute~="vh")) then
            return false,"invalid leader route"
        end
    elseif v.kind=="rect" then
        if not (coord(v.x1) and coord(v.x2) and coord(v.y1) and coord(v.y2) and v.x1<v.x2 and v.y1<v.y2) then return false,"invalid rectangle" end
    elseif v.kind=="circle" or v.kind=="ellipse" then
        local rx,ry=v.r or v.rx,v.r or v.ry
        if not coord(v.cx) or not coord(v.cy) or not range(rx,1e-7,10000000) or not range(ry,1e-7,10000000)
            or math.abs(v.cx)+rx>10000000 or math.abs(v.cy)+ry>10000000 then return false,"invalid oval" end
    else
        local pts=v.points
        if not list(pts,Model.MAX_POINTS) or #pts<(v.kind=="freehand" and 1 or 2)
            or ((v.kind=="line" or v.kind=="arrow") and #pts~=2) then return false,"invalid path" end
        for i,p in ipairs(pts) do
            if not object(p,pointKeys) or not coord(p.x) or not coord(p.y) then return false,"invalid point" end
            if i>1 and v.kind~="freehand" and p.x==pts[i-1].x and p.y==pts[i-1].y then return false,"duplicate point" end
        end
        if v.kind=="polygon" and not Shapes.polygon(pts) then return false,"invalid polygon" end
    end
    return true
end
local docKeys=keys("format version boardId revision layers items")
local layerKeys=keys("id name nameKey visible locked")
function Model.validate(doc)
    if not object(doc,docKeys) or not doc.format or doc.format~=Model.formatFor(doc.version) or not idOk(doc.boardId)
        or not integer(doc.revision) or not list(doc.items,Model.MAX_ITEMS) then return false,"invalid canvas document" end
    local layerIds={}
    if doc.layers==nil then layerIds.default=true
    else
        if not list(doc.layers,256) or #doc.layers<1 then return false,"invalid layers" end
        for _,l in ipairs(doc.layers) do
            if not object(l,layerKeys) or not idOk(l.id) or #l.id>64 or layerIds[l.id]
                or (l.name~=nil and (type(l.name)~="string" or #l.name>128 or not l.name:find("%S")))
                or (l.nameKey~=nil and (type(l.nameKey)~="string" or #l.nameKey>128))
                or (l.visible~=nil and type(l.visible)~="boolean") or (l.locked~=nil and type(l.locked)~="boolean") then return false,"invalid layer" end
            layerIds[l.id]=true
        end
    end
    local ids,count={},0
    for _,v in ipairs(doc.items) do
        local ok,err=Model.validateItem(v);if not ok then return false,err end
        count=count+Model.pointCount(v)
        if count>Model.MAX_POINTS then return false,"point budget" end
        if not layerIds[v.layerId or "default"] or ids[v.id] then return false,"unknown layer or duplicate item" end
        ids[v.id]=true
    end
    return true
end
function Model.new(boardId)
    if not idOk(boardId) then return nil,"invalid board id" end
    return {format=Model.FORMAT_V5,version=5,boardId=boardId,revision=0,layers={{id="default",nameKey="UI_CML_Canvas_LayerDefault",visible=true,locked=false}},items=Json.array({})}
end
-- Allocate within a bounded range even when the revision is near 2^53.
-- The counter wraps independently of the monotonic document revision.
function Model.idAllocator(doc,prefix)
    local used={};for _,v in ipairs(doc.items) do used[v.id]=true end
    local n=doc.revision+1
    return function()
        for i=1,2*Model.MAX_ITEMS+1 do
            if n>Model.MAX_REVISION then n=1 end
            local id=(prefix or "item").."_"..string.format("%.0f",n)
            n=n+1
            if not used[id] then used[id]=true;return id end
        end
    end
end
function Model.nextId(doc,prefix) return Model.idAllocator(doc,prefix)() end
function Model.add(doc,item)
    if type(item)~="table" or type(item.kind)~="string" then return false,"invalid item" end
    local copy=clone(item);copy.id=copy.id or Model.nextId(doc,copy.kind);copy.revision=doc.revision+1
    copy.generation=not item.id and copy.revision or nil
    local i,old=#doc.items+1,doc.revision;doc.items[i]=copy;doc.revision=copy.revision
    local ok,err=Model.checkEdit(doc);if not ok then doc.items[i]=nil;doc.revision=old;return false,err end
    return true,copy.id
end
local function writable(doc,item)
    if item.locked then return false end
    local id=item.layerId or "default"
    if not doc.layers then return id=="default" end
    for _,l in ipairs(doc.layers) do if l.id==id then return not l.locked and l.visible~=false end end
    return false
end
function Model.update(doc,id,patch,clearRoute)
    if not idOk(id) or type(patch)~="table" or patch.id~=nil or patch.layerId~=nil or patch.kind~=nil
        or patch.revision~=nil or patch.locked~=nil or patch.groupId~=nil then return false,"invalid update" end
    for i,item in ipairs(doc.items) do
        if item.id==id then
            if not writable(doc,item) then return false,"item locked" end
            if patch.generation~=nil and patch.generation~=item.generation then return false,"invalid update" end
            local nextItem=clone(item)
            for k,v in pairs(patch) do nextItem[k]=clone(v) end
            -- nil cannot travel in a Lua patch. Only a routed callout can
            -- request this explicit reset. Never allow clearing its target.
            if clearRoute then
                if clearRoute~=true or not item.leaderRoute or patch.leaderRoute~=nil then return false,"invalid route reset" end
                nextItem.leaderRoute=nil
            end
            local old=doc.revision
            nextItem.revision=old+1;doc.items[i]=nextItem;doc.revision=nextItem.revision
            local ok,err=Model.checkEdit(doc);if not ok then doc.items[i]=item;doc.revision=old;return false,err end
            return true
        end
    end
    return false,"canvas item not found"
end
function Model.remove(doc,id)
    if doc.revision>=Model.MAX_REVISION then return false,"revision limit" end
    for i,v in ipairs(doc.items) do
        if v.id==id then
            if not writable(doc,v) then return false,"item locked" end
            table.remove(doc.items,i);doc.revision=doc.revision+1;return true
        end
    end
    return false,"canvas item not found"
end
function Model.validateWire(doc,checkSize)
    local validate=checkSize and Model.checkEdit or Model.validate
    local ok,err=validate(doc);if not ok then return false,err end
    for _,item in ipairs(doc.items) do
        if item.style and item.style.fontId=="@follow" then return false,"local follow font marker" end
    end
    if doc.version~=Model.wireVersion(doc) and doc.version>=5 then return false,"canvas version mismatch" end
    return true
end
local function shallow(t)
    local result={}
    for k,v in pairs(t) do result[k]=v end
    return result
end
-- Share unchanged immutable items. Only the local store keeps the follow IDs.
function Model.freezeFonts(doc)
    local ok,err=Model.validate(doc);if not ok then return nil,err end
    local out,face=doc,nil
    for i,item in ipairs(doc.items) do
        if item.style and item.style.fontId=="@follow" then
            if out==doc then
                out=shallow(doc)
                out.items=Json.array(shallow(doc.items))
                face=require("CML_CanvasFonts").followFont()
            end
            local copy=shallow(item)
            copy.style=shallow(item.style)
            if face=="native" then copy.style.fontId,copy.style.fontVersion=nil,nil
            else copy.style.fontId,copy.style.fontVersion=face,1 end
            out.items[i]=copy
        end
    end
    return out
end
function Model.serializationDocument(doc)
    local source,err=Model.freezeFonts(doc);if not source then return nil,err end
    local dto=source
    local version=5
    if #source.items==0 or version~=source.version or source.format~=Model.FORMAT_V5 then
        dto={};for k,v in pairs(source) do dto[k]=v end
        if #source.items==0 then dto.items=Json.array({}) end
        dto.version=version
        dto.format=Model.formatFor(version)
    end
    return dto
end
function Model.serialize(doc)
    local dto,err=Model.serializationDocument(doc);if not dto then return nil,err end
    local raw,e=Json.encode(dto)
    if not raw then return nil,e end
    if #raw>Model.MAX_CHARS then return nil,"canvas too large" end
    return raw,dto
end
function Model.encode(doc)
    local raw,value=Model.serialize(doc)
    if not raw then return nil,value end
    return raw
end
-- Edit validation needs the exact size, but no serialized copy. Keep all
-- scalar reuse local to this pass. Even an unmarked in-place mutation of
-- another item, a point or a nested style must be observed immediately.
local objectMT,arrayMT=getmetatable(Json.object({})),getmetatable(Json.array({}))
local function plain(value,expected)
    local mt=getmetatable(value)
    return mt==nil or mt==expected
end
local function editLength(doc)
    if not plain(doc,objectMT) or not plain(doc.items,arrayMT) then return nil end
    local header={}
    for k,v in pairs(doc) do header[k]=v end
    header.items=Json.array({})
    local raw=Json.encode(header)
    if not raw then return nil end
    local total=#raw+math.max(0,#doc.items-1)
    local numbers,n={},0
    local function numberSize(value)
        local size=numbers[value]
        if size then return size end
        local encoded=Json.encode(value)
        if not encoded then return nil end
        size=#encoded
        if n<2048 then numbers[value]=size;n=n+1 end
        return size
    end
    for _,item in ipairs(doc.items) do
        if not plain(item,objectMT) then return nil end
        -- Nonempty object: braces less the final comma. Validated keys
        -- and identifiers use only characters that never need escaping.
        total=total+1
        for key,value in pairs(item) do
            total=total+#key+4
            if key=="points" then
                -- Nonempty array of {"x":X,"y":Y}, including separators.
                if not plain(value,arrayMT) then return nil end
                total=total+1+12*#value
                for _,point in ipairs(value) do
                    if not plain(point,objectMT) then return nil end
                    local x,y=numberSize(point.x),numberSize(point.y)
                    if not x or not y then return nil end
                    total=total+x+y
                end
            elseif key=="id" or key=="kind" or key=="layerId" or key=="groupId" then
                total=total+#value+2
            elseif type(value)=="number" then
                local size=numberSize(value)
                if not size then return nil end
                total=total+size
            else
                local encoded=Json.encode(value)
                if not encoded then return nil end
                total=total+#encoded
            end
        end
    end
    return total
end
function Model.checkEdit(doc)
    local ok,err=Model.validate(doc)
    if not ok then return nil,err end
    -- Use the canonical encoder for unusual depth limits and to preserve
    -- its exact error ordering whenever measurement encounters an error.
    -- The deepest valid table is the ink in a line style override.
    local size=Json.DEFAULT_MAX_DEPTH>=7 and editLength(doc)
    if not size then
        local raw,e=Model.encode(doc)
        if not raw then return nil,e end
        size=#raw
    end
    if size>Model.MAX_CHARS then return nil,"canvas too large" end
    return size
end
function Model.decode(raw)
    if type(raw)~="string" then return nil,"canvas data must be text" end
    local doc,err=Json.decode(raw,{maxDepth=12,maxLength=Model.MAX_CHARS})
    if not doc then return nil,err end
    local valid,e=Model.validateWire(doc,true);if not valid then return nil,e end
    return doc
end
return Model
