-- CML P3.25 icon catalog. Read-only bridge to B42 MapSymbolDefinitions.
-- The registry never mutates vanilla definitions and never guesses texture paths.
local Catalog={}
local Json=require("CML_JsonCodec")
Catalog.VERSION=1
Catalog._items={}
Catalog._recent={}
Catalog._favorites={}
Catalog._colors={}
Catalog._packs={}
Catalog._pendingIconPacks={}
Catalog._packMeta={}
Catalog._catalogSize=nil
Catalog._lastSource=nil
Catalog.MAX_PENDING_PACKS=64
Catalog._prefsLoaded=false

local function prefsIO(text)
    if type(getModStorage)~="function" then return nil end
    local ok,storage=pcall(getModStorage)
    if not ok or not storage then return nil end
    local path="icon_prefs.json"
    if text then
        local wok,writer=pcall(function() return storage:writer(path) end)
        if not wok or not writer then return nil end
        local wrote=pcall(function() writer:write(text);if writer.close then writer:close() end end)
        return wrote and true or nil
    end
    local exists=pcall(function() return storage:exists(path) end)
    if not exists then return nil end
    local rok,reader=pcall(function() return storage:reader(path) end)
    if not rok or not reader then return nil end
    local lines={}
    while true do
        local lok,line=pcall(function() return reader:readLine() end)
        if not lok or line==nil then break end
        lines[#lines+1]=line
    end
    if reader.close then pcall(function() reader:close() end) end
    return table.concat(lines,"\n")
end

local function localized(key)
    if not key then return "" end
    if type(getTextOrNull)=="function" then
        local ok,v=pcall(getTextOrNull,key)
        if ok and type(v)=="string" and v~=key then return v end
    end
    if type(getText)=="function" then
        local ok,v=pcall(getText,key)
        if ok and type(v)=="string" and v~=key then return v end
    end
    return key
end

function Catalog.loadPrefs()
    if Catalog._prefsLoaded then return end
    Catalog._prefsLoaded=true
    local ok,raw=pcall(prefsIO)
    if not ok or type(raw)~="string" or raw=="" then return end
    local decoded=Json.decode(raw)
    if type(decoded)~="table" then return end
    if type(decoded.recent)=="table" then
        for i=#decoded.recent,1,-1 do
            local id=decoded.recent[i]
            if type(id)=="string" and #Catalog._recent<6 then table.insert(Catalog._recent,1,id) end
        end
    end
    if type(decoded.favorites)=="table" then
        for id,value in pairs(decoded.favorites) do if value==true then Catalog._favorites[id]=true end end
    end
    if type(decoded.catalogSize)=="table" then
        local w,h=tonumber(decoded.catalogSize.w),tonumber(decoded.catalogSize.h)
        if w and h and w>=360 and w<=2400 and h>=260 and h<=1600 then
            Catalog._catalogSize={w=math.floor(w+0.5),h=math.floor(h+0.5)}
        end
    end
    if type(decoded.lastSource)=="string" and decoded.lastSource~="" then
        Catalog._lastSource=decoded.lastSource
    end
end

function Catalog.savePrefs()
    local payload={recent=Catalog._recent,favorites=Catalog._favorites}
    if Catalog._catalogSize then payload.catalogSize={w=Catalog._catalogSize.w,h=Catalog._catalogSize.h} end
    if Catalog._lastSource then payload.lastSource=Catalog._lastSource end
    local encoded=Json.encode(payload)
    if encoded then pcall(prefsIO,encoded) end
end

function Catalog.getCatalogSize()
    Catalog.loadPrefs()
    if not Catalog._catalogSize then return nil end
    return {w=Catalog._catalogSize.w,h=Catalog._catalogSize.h}
end

function Catalog.setCatalogSize(w,h)
    Catalog.loadPrefs()
    w,h=tonumber(w),tonumber(h)
    if not w or not h then return false end
    w=math.floor(math.max(360,math.min(2400,w))+0.5)
    h=math.floor(math.max(260,math.min(1600,h))+0.5)
    Catalog._catalogSize={w=w,h=h}
    Catalog.savePrefs()
    return true
end

function Catalog.getLastSource()
    Catalog.loadPrefs()
    return Catalog._lastSource
end

function Catalog.setLastSource(id)
    Catalog.loadPrefs()
    if type(id)~="string" or id=="" then return false end
    if Catalog._lastSource==id then return true end
    Catalog._lastSource=id
    Catalog.savePrefs()
    return true
end

local vanilla={
"ArrowEast","ArrowNorth","ArrowSouth","ArrowWest","ArrowNorthWest","ArrowNorthEast","ArrowSouthWest","ArrowSouthEast",
"Apple","Asterisk","Axe","Boat","Burger","Checkmark","Club","Diamond","Heart","Spade","Cross","DollarSign","Exclamation",
"FaceDead","FaceHappy","FaceSad","Fire","Fish","Garbage","Gears","Gun","House","KnifeFork","Leaf","Lightning","Lock",
"MedCross","Moon","Circle","Pill","Question","Radiation","Skull","Star","Sun","Target","Tent","Trap","Waves","Wrench","X","Z","VHS",
"Triangle","Tree","Tire","SteeringWheel","Snowflake","Skyscraper","Shirt","Sheep","Rabbit","Cow","Deer","Pig","Chicken","Rodent","Raccoon","Turkey","Bird","Police","Pawprint","Lightbulb","Ladder","Knife","Key","Heartbroken","Hammer","Furnace","Fuel","Flower","Eye","Egg","Door","CrossedSwords","Columns","Bullets","Book","Bomb","Bed","Baseball","Armor","Anvil"
}

local builtin={}
for _,id in ipairs(vanilla) do builtin[id]=true end
function Catalog.builtin(id) return builtin[id]==true end

local function category(id)
    local s=id:lower()
    if s:find("arrow") or s=="x" or s=="z" or s:find("triangle") then return "navigation" end
    if s:find("animal") or s:find("bird") or s:find("cow") or s:find("pig") or s:find("sheep") or s:find("rabbit") or s:find("deer") or s:find("chicken") or s:find("rodent") or s:find("raccoon") or s:find("turkey") then return "nature" end
    if s:find("weapon") or s:find("gun") or s:find("knife") or s:find("hammer") or s:find("axe") or s:find("sword") or s:find("armor") then return "survival" end
    if s:find("house") or s:find("door") or s:find("bed") or s:find("furnace") or s:find("fuel") or s:find("ladder") then return "place" end
    return "general"
end

local function defFor(id)
    if not MapSymbolDefinitions or not MapSymbolDefinitions.getInstance then return nil end
    local ok,d=pcall(function() return MapSymbolDefinitions.getInstance():getSymbolById(id) end)
    return ok and d or nil
end

local function inspect(id,meta)
    local d=defFor(id)
    local texture=nil
    if d and d.getTexturePath then
        local ok,v=pcall(function() return d:getTexturePath() end)
        if ok and type(v)=="string" then texture=v end
    end
    local tab=nil
    if d and d.getTab then local ok,v=pcall(function() return d:getTab() end);if ok and type(v)=="string" and v~="" then tab=v end end
    local item={id=id,label=(meta and meta.label) or id,tab=tab,category=(meta and meta.category) or tab or category(id),source=(meta and meta.source) or "vanilla",texturePath=texture,available=d~=nil,missing=d==nil,overridden=(meta and meta.overridden)==true}
    if d and d.getWidth then local ok,v=pcall(function() return d:getWidth() end); if ok then item.width=v end end
    if d and d.getHeight then local ok,v=pcall(function() return d:getHeight() end); if ok then item.height=v end end
    return item
end

function Catalog.register(id,meta)
    if type(id)~="string" or id=="" or #id>128 or id:find("[%c/\\]") then return false,"invalid_id" end
    local old=Catalog._items[id]
    local item=inspect(id,meta)
    if meta and type(meta.texturePath)=="string" and meta.texturePath~="" then item.texturePath=meta.texturePath end
    if old and old.source~=item.source then item.overridden=true end
    Catalog._items[id]=item
    return true,item
end

function Catalog.refresh(extra)
    for _,id in ipairs(vanilla) do Catalog.register(id,{source="vanilla"}) end
    if type(extra)=="table" then for _,id in ipairs(extra) do Catalog.register(id,{source="third_party"}) end end
    local inst=nil
    if MapSymbolDefinitions and MapSymbolDefinitions.getInstance then
        local ok,v=pcall(function() return MapSymbolDefinitions.getInstance() end)
        if ok then inst=v end
    end
    if inst then
        -- B42 uses a zero-based registry, including definitions added by mods.
        if inst.getSymbolCount and inst.getSymbolByIndex then
            local ok,n=pcall(function() return inst:getSymbolCount() end)
            if ok and type(n)=="number" then
                local seen={}
                for i=0,n-1 do
                    local read,id=pcall(function() return inst:getSymbolByIndex(i):getId() end)
                    if read and type(id)=="string" then
                        local old=Catalog._items[id]
                        local source=builtin[id] and "vanilla" or "third_party"
                        Catalog.register(id,{source=source,overridden=seen[id] or (old and old.overridden)})
                        seen[id]=true
                    end
                end
                return Catalog.list()
            end
        end
        local list=nil
        for _,name in ipairs({"getSymbolIds","getAllSymbolIds","getSymbols"}) do
            if type(inst[name])=="function" then local ok,v=pcall(function() return inst[name](inst) end); if ok and type(v)=="table" then list=v;break end end
        end
        if list then for _,v in pairs(list) do local id=type(v)=="string" and v or (type(v)=="table" and (v.id or v.symbolId)); if id then Catalog.register(id,{source="registry"}) end end end
    end
    return Catalog.list()
end

function Catalog.get(id) return Catalog._items[id] end
function Catalog.registerIconPack(packDef)
    if type(packDef)~="table" or type(packDef.packId)~="string" or packDef.packId=="" then return false,"invalid_pack" end
    if type(packDef.icons)~="table" then return false,"invalid_icons" end
    local pid=packDef.packId
    if not pid:match("^[A-Za-z0-9_%-]+$") then return false,"invalid_pack_id" end
    local function safe(path)
        return type(path)=="string" and path:match("^media/") and not path:find("%.%.",1,true)
            and path:lower():match("%.png$")~=nil
    end
    for _,icon in ipairs(packDef.icons) do
        if type(icon)=="table" and icon.texturePath and not safe(icon.texturePath) then return false,"unsafe_texture_path" end
        if type(icon)=="table" and icon.maskPath and not safe(icon.maskPath) then return false,"unsafe_mask_path" end
    end
    if Catalog._packs[pid] then return false,"duplicate_pack" end
    Catalog._packs[pid]=packDef
    Catalog._packMeta[pid]={name=packDef.name or pid,colorMode=packDef.defaultColorMode or "tint",displaySize=packDef.defaultDisplaySize or 36,tabs=packDef.tabs}
    for _,icon in ipairs(packDef.icons) do
        if type(icon) == "table" and type(icon.key)=="string" and icon.key~="" then
            local id=pid..":"..icon.key
            Catalog.register(id,{label=icon.label or icon.name or icon.key,category=icon.category,source=packDef.source or "community",texturePath=icon.texturePath})
            local item=Catalog._items[id]
            item.packId=pid; item.iconKey=icon.key; item.tags=icon.tags; item.defaultAnchor=icon.defaultAnchor
            item.tintMode=icon.tintMode or "auto"; item.colorMode=icon.colorMode or packDef.defaultColorMode or "tint"
            item.displaySize=icon.displaySize or packDef.defaultDisplaySize;item.nameKey=icon.nameKey;item.tagsKey=icon.tagsKey
        end
    end
    return true
end
function Catalog.loadManifest(manifest)
    if type(manifest)~="table" or type(manifest.packs)~="table" then return 0 end
    local count=0
    for pid,meta in pairs(manifest.meta or {}) do Catalog._packMeta[pid]=meta end
    for id,entry in pairs(manifest.packs) do
        if type(id)=="string" and type(entry)=="table" and type(entry.texturePath)=="string" then
            local sep=id:find(":",1,true)
            local pid=sep and id:sub(1,sep-1) or "community"
            local key=sep and id:sub(sep+1) or id
            local meta=Catalog._packMeta[pid] or {}
            local item=Catalog.register(id,{label=key,category=entry.category or "symbol",source="community",texturePath=entry.texturePath})
            item=Catalog._items[id]
            item.packId=pid;item.iconKey=key;item.maskPath=entry.maskPath
            item.tintMode=entry.tintMode or "auto";item.colorMode=entry.colorMode or meta.colorMode or "tint"
            item.displaySize=entry.displaySize or meta.displaySize or 36;item.defaultAnchor={entry.anchorX or .5,entry.anchorY or .5}
            item.nameKey=entry.nameKey;item.tagsKey=entry.tagsKey;item.packNameKey=meta.nameKey
            count=count+1
        end
    end
    return count
end
function Catalog.registerIconPackPending(packDef)
    if type(packDef)~="table" then return false end
    if #Catalog._pendingIconPacks>=Catalog.MAX_PENDING_PACKS then return false,"queue_full" end
    Catalog._pendingIconPacks[#Catalog._pendingIconPacks+1]=packDef
    return true
end
function Catalog.flushPendingIconPacks()
    local pending=Catalog._pendingIconPacks; Catalog._pendingIconPacks={}
    for _,p in ipairs(pending) do Catalog.registerIconPack(p) end
    return #pending
end
function Catalog.resolveTexture(id)
    local item=Catalog._items[id] or (type(id)=="string" and Catalog.register(id) and Catalog._items[id])
    return item and item.texturePath
end
function Catalog.list(filter)
    local out={}; filter=filter or ""
    for _,v in pairs(Catalog._items) do local q=(v.id.." "..v.label.." "..v.category):lower(); if filter=="" or q:find(filter:lower(),1,true) then out[#out+1]=v end end
    table.sort(out,function(a,b) return a.id<b.id end); return out
end
function Catalog.search(query,filter)
    query=(query or ""):lower();filter=filter or {}
    local out={}
    for _,v in ipairs(Catalog.list()) do
        local tags=v.tags
        local tagText=type(tags)=="table" and table.concat(tags," ") or tostring(tags or "")
        tagText=tagText.." "..localized(v.tagsKey)
        local hay=(v.id.." "..tostring(v.label or "").." "..tostring(v.category or "").." "..tostring(v.tab or "").." "..tagText):lower()
        local sourceOk=not filter.source or filter.source=="all" or v.source==filter.source or v.packId==filter.source
        local categoryOk=not filter.category or filter.category=="all" or v.category==filter.category or v.tab==filter.category
        if sourceOk and categoryOk and (query=="" or hay:find(query,1,true)) then out[#out+1]=v end
    end
    table.sort(out,function(a,b) return a.id<b.id end)
    return out
end
local sourceOrder={all=1,vanilla=2,third_party=3,cml_hand=4,cml_mono=5,cml_anime=6,cml_anon=7,cml_anon_head=8}
local semanticAlias={locations="place",place="place",loot="loot",survival="loot",navigation="navigation",nature="nature",symbols="symbol",symbol="symbol",general="symbol",character="character"}
function Catalog.semanticCategory(v)
    if not v then return "symbol" end
    local raw=tostring(v.category or v.tab or "symbol"):lower()
    if semanticAlias[raw] then return semanticAlias[raw] end
    local tab=tostring(v.tab or ""):lower()
    if semanticAlias[tab] then return semanticAlias[tab] end
    return "symbol"
end
function Catalog.sources()
    local out={{id="all",labelKey="All"},{id="vanilla",labelKey="Vanilla"},{id="third_party",labelKey="ThirdParty"}}
    for pid,meta in pairs(Catalog._packMeta) do out[#out+1]={id=pid,labelKey=meta.nameKey,label=meta.name or pid} end
    table.sort(out,function(a,b)
        if a.id==b.id then return false end
        local oa,ob=sourceOrder[a.id] or 99,sourceOrder[b.id] or 99
        if oa~=ob then return oa<ob end
        return a.id<b.id
    end)
    return out
end
function Catalog.packMeta(pid) return Catalog._packMeta[pid] end
function Catalog.categories()
    local out={place=true,loot=true,navigation=true,nature=true,symbol=true,character=true}; return out
end
function Catalog.noteRecent(id)
    Catalog.loadPrefs()
    if not Catalog._items[id] then return false end
    for i=#Catalog._recent,1,-1 do if Catalog._recent[i]==id then table.remove(Catalog._recent,i) end end
    table.insert(Catalog._recent,1,id); while #Catalog._recent>6 do table.remove(Catalog._recent) end; Catalog.savePrefs();return true
end
function Catalog.recent() Catalog.loadPrefs();local out={}; for i,id in ipairs(Catalog._recent) do out[i]=Catalog._items[id] end; return out end
function Catalog.toggleFavorite(id) Catalog.loadPrefs();if not Catalog._items[id] then return false end; Catalog._favorites[id]=not Catalog._favorites[id]; Catalog.savePrefs();return Catalog._favorites[id] end
function Catalog.isFavorite(id) return Catalog._favorites[id]==true end
function Catalog.setColor(id,color) if type(color)~="table" or not Catalog._items[id] then return false end; Catalog._colors[id]={r=color.r,g=color.g,b=color.b,a=color.a}; return true end
function Catalog.color(id) return Catalog._colors[id] end
function Catalog.refreshVanilla() return Catalog.refresh() end

Catalog.refresh()
Catalog.loadPrefs()
CustomMapLabels = CustomMapLabels or {}
CustomMapLabels.registerIconPack = function(packDef)
    return Catalog.registerIconPackPending(packDef)
end
Catalog.flushPendingIconPacks()
return Catalog
